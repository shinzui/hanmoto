{-# LANGUAGE DeriveAnyClass #-}
{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Server.RoleJournal
  ( RoleIntent (..),
    reserveRoleIntent,
    readRoleIntent,
    pendingRoleIntent,
    finishRoleIntent,
    withRoleFence,
    membershipChange,
    finishMembershipIntent,
    recordCreatedMembership,
    recordSettledIntent,
    pendingIntentPublications,
    readLinkCleanup,
    finishLinkCleanup,
    pendingCleanups,
  )
where

import Control.Exception (bracket)
import Control.Monad (forM_, void, when)
import Data.Aeson (FromJSON, ToJSON, Value, object, (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Types (Pair)
import Data.KindID qualified as KindID
import Data.List (sortOn)
import Data.Maybe (fromMaybe, isJust, isNothing)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import GHC.Generics (Generic)
import Hanmoto.Api.Publication (MembershipResult)
import Hanmoto.Collection.Activity qualified as CA
import Hanmoto.Collection.Store qualified as Collections
import Hanmoto.Publication.Activity qualified as Activity
import Hanmoto.Publication.Identity (CollectionId, PublicationId)
import Hanmoto.Server.Authority (RelationChange (..))
import Hasql.Connection qualified as Connection
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Session qualified as Session
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)

data RoleIntent = RoleIntent
  { actor :: !Text,
    session :: !(Maybe Text),
    operation :: !Text,
    fingerprint :: !Text,
    relations :: ![RelationChange],
    owner :: !(Maybe Text),
    administrative :: !(Maybe Bool)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

reserveRoleIntent :: (Store :> es) => PublicationId -> RoleIntent -> Eff es ()
reserveRoleIntent publication intent =
  runTransaction $
    Tx.statement (intentScope publication intent ["intent" .= intent]) $
      statement
        """
        INSERT INTO hanmoto.publication_role_intents (publication_id, actor, operation_key, intent_digest, intent)
        SELECT publication, actor, operation, fingerprint, intent
        FROM jsonb_to_record($1) AS request(publication text, actor text, operation text, fingerprint text, intent jsonb)
        """
        Dec.noResult

readRoleIntent :: (Store :> es) => PublicationId -> Text -> Text -> Eff es (Maybe (RoleIntent, Maybe Value))
readRoleIntent publication actor operation =
  runTransaction $
    Tx.statement (object ["publication" .= KindID.toText publication, "actor" .= actor, "operation" .= operation]) $
      statement
        """
        SELECT journal.intent, journal.result FROM hanmoto.publication_role_intents journal
        CROSS JOIN jsonb_to_record($1) AS request(publication text, actor text, operation text)
        WHERE (journal.publication_id, journal.actor, journal.operation_key) = (request.publication, request.actor, request.operation)
        """
        (Dec.rowMaybe ((,) <$> Dec.column (Dec.nonNullable json) <*> Dec.column (Dec.nullable json)))

pendingRoleIntent :: (Store :> es) => PublicationId -> Eff es (Maybe RoleIntent)
pendingRoleIntent publication =
  runTransaction $
    Tx.statement (object ["publication" .= KindID.toText publication]) $
      statement
        """
        SELECT intent FROM hanmoto.publication_role_intents
        WHERE publication_id = ($1->>'publication') AND result IS NULL
        """
        (Dec.rowMaybe (Dec.column (Dec.nonNullable json)))

finishRoleIntent :: (ToJSON result) => PublicationId -> RoleIntent -> UTCTime -> result -> Tx.Transaction Bool
finishRoleIntent publication intent instant result = do
  completed <-
    Tx.statement (intentScope publication intent ["result" .= result]) $
      statement
        """
        UPDATE hanmoto.publication_role_intents AS journal SET result = request.result
        FROM jsonb_to_record($1) AS request(publication text, actor text, operation text, fingerprint text, result jsonb)
        WHERE (journal.publication_id, journal.actor, journal.operation_key, journal.intent_digest) =
              (request.publication, request.actor, request.operation, request.fingerprint)
          AND journal.result IS NULL
        RETURNING 1
        """
        (Dec.rowMaybe (Dec.column (Dec.nonNullable Dec.int4)))
  when (isJust completed && isNothing (membershipChange intent) && isNothing intent.owner && not (null intent.relations)) $
    void $
      Activity.recordActivity $
        Activity.ActivityRecord
          (KindID.toText publication)
          ("role:" <> intent.actor <> ":" <> intent.operation)
          instant
          Activity.RoleChanged
          intent.actor
          intent.session
          Nothing
          Nothing
          (fromMaybe False intent.administrative)
          (object ["changes" .= intent.relations])

  pure (isJust completed)

membershipChange :: RoleIntent -> Maybe (Maybe CollectionId, Maybe CollectionId)
membershipChange intent = case intent.relations of
  [JoinCollection c] -> Just (Nothing, Just c)
  [LeaveCollection c] -> Just (Just c, Nothing)
  [LeaveCollection c, JoinCollection d] -> Just (Just c, Just d)
  _ -> Nothing

recordSettledIntent :: (ToJSON result) => PublicationId -> RoleIntent -> result -> Tx.Transaction ()
recordSettledIntent p intent result =
  Tx.statement (intentScope p intent ["intent" .= intent, "result" .= result]) $
    statement
      """
      INSERT INTO hanmoto.publication_role_intents(publication_id,actor,operation_key,intent_digest,intent,result)
      VALUES ($1->>'publication',$1->>'actor',$1->>'operation',$1->>'fingerprint',$1->'intent',$1->'result')
      ON CONFLICT (publication_id,actor,operation_key) DO NOTHING
      """
      Dec.noResult

finishMembershipIntent :: PublicationId -> RoleIntent -> UTCTime -> MembershipResult -> Tx.Transaction ()
finishMembershipIntent p intent instant result = do
  completed <- finishRoleIntent p intent instant result
  when completed $ forM_ (membershipChange intent) $ \(previous, target) ->
    projectMembership False p intent instant previous target

recordCreatedMembership :: PublicationId -> RoleIntent -> UTCTime -> CollectionId -> Tx.Transaction ()
recordCreatedMembership p intent instant c = projectMembership True p intent instant Nothing (Just c)

projectMembership :: Bool -> PublicationId -> RoleIntent -> UTCTime -> Maybe CollectionId -> Maybe CollectionId -> Tx.Transaction ()
projectMembership created p intent instant previous target = do
  let pub = KindID.toText p
      admin = fromMaybe False intent.administrative
      key = (if created then "-created:" else ":") <> intent.actor <> ":" <> intent.operation
      record c kind =
        void $
          CA.recordCollectionActivity $
            CA.CollectionActivityRecord c ((if created then "member-created:" else "member:") <> pub <> ":" <> intent.actor <> ":" <> intent.operation) instant kind intent.actor intent.session admin (object ["publication" .= p])
  case target of
    Nothing -> void (Collections.deleteMembership p)
    Just c -> void (Collections.putMembership p c intent.actor instant)
  void $
    Activity.recordActivity $
      Activity.ActivityRecord
        pub
        ("collection" <> key)
        instant
        Activity.CollectionChanged
        intent.actor
        intent.session
        Nothing
        Nothing
        admin
        (object ["collection" .= target, "previous" .= previous])
  -- Concurrent opposite moves must update the two collection rows in the same order.
  let changes = [(c, CA.CollectionPublicationRemoved) | Just c <- [previous]] <> [(c, CA.CollectionPublicationAdded) | Just c <- [target]]
  forM_ (sortOn fst changes) (uncurry record)

pendingIntentPublications :: (Store :> es) => Eff es [PublicationId]
pendingIntentPublications =
  runTransaction $
    Tx.statement () $
      preparable
        "SELECT to_jsonb(publication_id) FROM hanmoto.publication_role_intents WHERE result IS NULL"
        Enc.noParams
        (Dec.rowList (Dec.column (Dec.nonNullable json)))

pendingCleanups :: (Store :> es) => Eff es [PublicationId]
pendingCleanups =
  runTransaction $
    Tx.statement () $
      preparable
        "SELECT to_jsonb(publication_id) FROM hanmoto.collection_link_cleanup"
        Enc.noParams
        (Dec.rowList (Dec.column (Dec.nonNullable json)))

readLinkCleanup :: PublicationId -> Tx.Transaction (Maybe CollectionId)
readLinkCleanup p =
  Tx.statement (KindID.toText p) $
    preparable
      "SELECT to_jsonb(collection_id) FROM hanmoto.collection_link_cleanup WHERE publication_id=$1"
      (Enc.param (Enc.nonNullable Enc.text))
      (Dec.rowMaybe (Dec.column (Dec.nonNullable json)))

finishLinkCleanup :: PublicationId -> CollectionId -> Tx.Transaction ()
finishLinkCleanup p c =
  Tx.statement (object ["publication" .= p, "collection" .= c]) $
    statement
      "DELETE FROM hanmoto.collection_link_cleanup WHERE publication_id=$1->>'publication' AND collection_id=$1->>'collection'"
      Dec.noResult

intentScope :: PublicationId -> RoleIntent -> [Pair] -> Value
intentScope publication intent fields =
  object $
    [ "publication" .= KindID.toText publication,
      "actor" .= intent.actor,
      "operation" .= intent.operation,
      "fingerprint" .= intent.fingerprint
    ]
      <> fields

withRoleFence :: Settings.Settings -> PublicationId -> IO a -> IO (Either () a)
withRoleFence settings publication action =
  bracket (Connection.acquire (settings <> Settings.other "connect_timeout" "5")) (either (const (pure ())) Connection.release) $ \case
    Left _ -> pure (Left ())
    Right connection -> do
      locked <- Connection.use connection $ do
        Session.statement () (preparable "SET lock_timeout = '5s'" Enc.noParams Dec.noResult)
        Session.statement ("hanmoto:roles:" <> KindID.toText publication) $
          preparable
            "SELECT pg_advisory_lock(hashtextextended($1, 0))"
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
