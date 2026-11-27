{-# LANGUAGE DeriveAnyClass #-}
{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Server.RoleJournal
  ( RoleIntent (..),
    reserveRoleIntent,
    readRoleIntent,
    pendingRoleIntent,
    finishRoleIntent,
    withRoleFence,
  )
where

import Control.Exception (bracket)
import Control.Monad (void, when)
import Data.Aeson (FromJSON, ToJSON, Value, object, (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Types (Pair)
import Data.KindID qualified as KindID
import Data.Maybe (fromMaybe, isJust, isNothing)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import GHC.Generics (Generic)
import Hanmoto.Api.Publication (MutationResult)
import Hanmoto.Publication.Activity qualified as Activity
import Hanmoto.Publication.Identity (PublicationId)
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

readRoleIntent :: (Store :> es) => PublicationId -> Text -> Text -> Eff es (Maybe (RoleIntent, Maybe MutationResult))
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

finishRoleIntent :: PublicationId -> RoleIntent -> UTCTime -> MutationResult -> Tx.Transaction ()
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
  when (isJust completed && isNothing intent.owner && not (null intent.relations)) $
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
