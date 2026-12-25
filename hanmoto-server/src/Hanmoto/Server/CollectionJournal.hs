{-# LANGUAGE DeriveAnyClass #-}
{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Server.CollectionJournal (CollectionIntent (..), CollectionAction (..), FenceMode (..), withCollectionFence, reserveCollectionIntent, readCollectionIntent, pendingCollectionIntent, finishCollectionIntent, hasPendingMembership, interruptedDeletes) where

import Control.Exception (bracket)
import Control.Monad (void, when)
import Data.Aeson (FromJSON, ToJSON, Value, object, (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Types (Pair)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import GHC.Generics (Generic)
import Hanmoto.Collection.Activity qualified as Activity
import Hanmoto.Collection.Api (CollectionResult (..))
import Hanmoto.Collection.Store qualified as Store
import Hanmoto.Publication.Activity qualified as PA
import Hanmoto.Publication.Identity (CollectionId)
import Hanmoto.Server.Authority (RelationChange)
import Hasql.Connection qualified as Connection
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Session qualified as Session
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)

data FenceMode = ExclusiveFence | SharedFence

data CollectionAction
  = CreateCollection !Text !(Maybe Text) !Text ![RelationChange] -- title, description, owner, roles
  | RenameCollection !Text !(Maybe Text)
  | ChangeCollectionRoles ![RelationChange]
  | TransferCollection !(Maybe Text) ![RelationChange] -- new owner; Nothing when unchanged
  | DeleteCollection
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

data CollectionIntent = CollectionIntent
  { actor :: !Text,
    session :: !(Maybe Text),
    operation :: !Text,
    fingerprint :: !Text,
    administrative :: !Bool,
    action :: !CollectionAction
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

reserveCollectionIntent :: (Store :> es) => CollectionId -> CollectionIntent -> Eff es ()
reserveCollectionIntent collection intent =
  runTransaction $
    Tx.statement (intentScope collection intent ["intent" .= intent]) $
      statement
        """
        INSERT INTO hanmoto.collection_intents (collection_id, actor, operation_key, fingerprint, intent)
        SELECT collection, actor, operation, fingerprint, intent
        FROM jsonb_to_record($1) AS request(collection text, actor text, operation text, fingerprint text, intent jsonb)
        """
        Dec.noResult

readCollectionIntent :: (Store :> es) => CollectionId -> Text -> Text -> Eff es (Maybe (CollectionIntent, Maybe CollectionResult))
readCollectionIntent collection actor operation =
  runTransaction $
    Tx.statement (object ["collection" .= KindID.toText collection, "actor" .= actor, "operation" .= operation]) $
      statement
        """
        SELECT journal.intent, journal.result FROM hanmoto.collection_intents journal
        CROSS JOIN jsonb_to_record($1) AS request(collection text, actor text, operation text)
        WHERE (journal.collection_id, journal.actor, journal.operation_key) = (request.collection, request.actor, request.operation)
        """
        (Dec.rowMaybe ((,) <$> Dec.column (Dec.nonNullable json) <*> Dec.column (Dec.nullable json)))

pendingCollectionIntent :: (Store :> es) => CollectionId -> Eff es (Maybe CollectionIntent)
pendingCollectionIntent collection =
  runTransaction $
    Tx.statement (object ["collection" .= KindID.toText collection]) $
      statement
        """
        SELECT intent FROM hanmoto.collection_intents
        WHERE collection_id = ($1->>'collection') AND result IS NULL
        """
        (Dec.rowMaybe (Dec.column (Dec.nonNullable json)))

hasPendingMembership :: (Store :> es) => CollectionId -> Eff es Bool
hasPendingMembership c =
  runTransaction $
    Tx.statement (KindID.toText c) $
      preparable
        """
        SELECT EXISTS (
          SELECT 1 FROM hanmoto.publication_role_intents j,
            jsonb_array_elements(j.intent->'relations') AS rel
          WHERE result IS NULL AND rel->>'tag' IN ('JoinCollection','LeaveCollection') AND rel->>'contents'=$1)
        """
        (Enc.param (Enc.nonNullable Enc.text))
        (Dec.singleRow (Dec.column (Dec.nonNullable Dec.bool)))

interruptedDeletes :: (Store :> es) => Eff es [(CollectionId, CollectionIntent)]
interruptedDeletes =
  runTransaction $
    Tx.statement () $
      preparable
        """
        SELECT to_jsonb(collection_id),intent FROM hanmoto.collection_intents
        WHERE result IS NULL AND created_at < clock_timestamp() - interval '1 minute'
          AND intent->'action'->>'tag'='DeleteCollection'
        """
        Enc.noParams
        (Dec.rowList ((,) <$> Dec.column (Dec.nonNullable json) <*> Dec.column (Dec.nonNullable json)))

finishCollectionIntent :: CollectionId -> CollectionIntent -> UTCTime -> Tx.Transaction CollectionResult
finishCollectionIntent c intent instant = do
  -- Lock the receipt before touching projections. A second finisher reads
  -- the committed result and cannot append another activity entry.
  let scope = intentScope c intent []
  previous <-
    Tx.statement scope $
      statement
        """
        SELECT result FROM hanmoto.collection_intents
        WHERE (collection_id,actor,operation_key,fingerprint)=($1->>'collection',$1->>'actor',$1->>'operation',$1->>'fingerprint')
        FOR UPDATE
        """
        (Dec.singleRow (Dec.column (Dec.nullable json)))
  case previous of
    Just result -> pure result
    Nothing -> do
      changed <- project
      let result = CollectionResult (KindID.toText c) changed
      Tx.statement (intentScope c intent ["result" .= result]) $
        statement
          """
          UPDATE hanmoto.collection_intents SET result=$1->'result',completed_at=clock_timestamp()
          WHERE (collection_id,actor,operation_key)=($1->>'collection',$1->>'actor',$1->>'operation') AND result IS NULL
          """
          Dec.noResult
      pure result
  where
    record kind details =
      void $
        Activity.recordCollectionActivity $
          Activity.CollectionActivityRecord c (Activity.collectionKindText kind <> ":" <> intent.fingerprint) instant kind intent.actor intent.session intent.administrative details
    project = case intent.action of
      CreateCollection title description owner _ -> do
        Store.insertCollection c title description owner intent.actor instant
        record Activity.CollectionCreated (object ["title" .= title])
        pure True
      RenameCollection title description -> do
        changed <- Store.renameCollectionRow c title description
        when changed $ record Activity.CollectionRenamed (object ["title" .= title])
        pure changed
      ChangeCollectionRoles changes -> do
        record Activity.CollectionRoleChanged (object ["changes" .= changes])
        pure True
      TransferCollection Nothing _ -> pure False
      TransferCollection (Just owner) _ -> do
        Store.setCollectionOwner c owner
        record Activity.CollectionOwnerTransferred (object ["owner" .= owner])
        pure True
      DeleteCollection -> do
        released <- Store.releaseMembers c
        mapM_
          ( \pub ->
              void $
                PA.recordActivity $
                  PA.ActivityRecord
                    (KindID.toText pub)
                    ("collection:released:" <> KindID.toText c)
                    instant
                    PA.CollectionChanged
                    intent.actor
                    intent.session
                    Nothing
                    Nothing
                    intent.administrative
                    (object ["collection" .= Json.Null, "previous" .= c])
          )
          released
        Store.entombCollection c
        Activity.eraseCollectionActivity c
        Tx.statement (intentScope c intent []) $
          statement
            "DELETE FROM hanmoto.collection_intents WHERE collection_id=$1->>'collection' AND result IS NOT NULL"
            Dec.noResult
        record Activity.CollectionDeleted (object ["released" .= length released])
        pure True

intentScope :: CollectionId -> CollectionIntent -> [Pair] -> Value
intentScope collection intent fields =
  object $
    [ "collection" .= KindID.toText collection,
      "actor" .= intent.actor,
      "operation" .= intent.operation,
      "fingerprint" .= intent.fingerprint
    ]
      <> fields

withCollectionFence :: Settings.Settings -> FenceMode -> CollectionId -> IO a -> IO (Either () a)
withCollectionFence settings mode collection action =
  bracket (Connection.acquire (settings <> Settings.other "connect_timeout" "5")) (either (const (pure ())) Connection.release) $ \case
    Left _ -> pure (Left ())
    Right connection -> do
      locked <- Connection.use connection $ do
        Session.statement () (preparable "SET lock_timeout = '5s'" Enc.noParams Dec.noResult)
        Session.statement ("hanmoto:collection:" <> KindID.toText collection) $
          preparable
            (case mode of ExclusiveFence -> "SELECT pg_advisory_lock(hashtextextended($1, 0))"; SharedFence -> "SELECT pg_advisory_lock_shared(hashtextextended($1, 0))")
            (Enc.param (Enc.nonNullable Enc.text))
            Dec.noResult
      case locked of
        Left _ -> pure (Left ())
        Right () -> Right <$> action

statement :: Text -> Dec.Result a -> Statement Value a
statement sql = preparable sql (Enc.param (Enc.nonNullable Enc.jsonb))

json :: (FromJSON a) => Dec.Value a
json = Dec.refine parse Dec.jsonb
  where
    parse value = case Json.fromJSON value of
      Json.Error failure -> Left (Text.pack failure)
      Json.Success parsed -> Right parsed
