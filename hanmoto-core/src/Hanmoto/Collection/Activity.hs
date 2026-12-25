{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Collection.Activity (CollectionActivityKind (..), collectionKindText, CollectionActivityRecord (..), CollectionActivityRow (..), recordCollectionActivity, readCollectionActivityPage, eraseCollectionActivity) where

import Data.Aeson (FromJSON (..), ToJSON (..), Value, object, withText, (.=))
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (find)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hanmoto.Publication.Identity (CollectionId)
import Hasql.Decoders qualified as Dec
import Hasql.DynamicStatements.Snippet qualified as Snippet
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Hasql

data CollectionActivityKind
  = CollectionCreated
  | CollectionRenamed
  | CollectionRoleChanged
  | CollectionOwnerTransferred
  | CollectionPublicationAdded
  | CollectionPublicationRemoved
  | CollectionDeleted
  deriving stock (Eq, Show, Enum, Bounded)

collectionKindText :: CollectionActivityKind -> Text
collectionKindText = \case
  CollectionCreated -> "created"
  CollectionRenamed -> "renamed"
  CollectionRoleChanged -> "role_changed"
  CollectionOwnerTransferred -> "owner_transferred"
  CollectionPublicationAdded -> "publication_added"
  CollectionPublicationRemoved -> "publication_removed"
  CollectionDeleted -> "deleted"

parseKind :: Text -> Either Text CollectionActivityKind
parseKind name = maybe (Left "Unknown collection activity") Right (find ((== name) . collectionKindText) [minBound .. maxBound])

instance ToJSON CollectionActivityKind where
  toJSON = toJSON . collectionKindText

instance FromJSON CollectionActivityKind where
  parseJSON = withText "collection activity" (either (fail . Text.unpack) pure . parseKind)

data CollectionActivityRecord = CollectionActivityRecord
  { collection :: !CollectionId,
    sourceKey :: !Text,
    recordedAt :: !UTCTime,
    kind :: !CollectionActivityKind,
    actor :: !Text,
    agentSession :: !(Maybe Text),
    administrative :: !Bool,
    details :: !Value
  }

data CollectionActivityRow = CollectionActivityRow {activityId :: !Int64, entry :: !CollectionActivityRecord}

recordCollectionActivity :: CollectionActivityRecord -> Tx.Transaction Bool -- also moves updated_at
recordCollectionActivity r =
  Tx.statement (object ["id" .= r.collection, "source" .= r.sourceKey, "instant" .= r.recordedAt, "kind" .= r.kind, "actor" .= r.actor, "session" .= r.agentSession, "admin" .= r.administrative, "details" .= r.details]) $
    preparable
      """
      WITH inserted AS (
        INSERT INTO hanmoto.collection_activity (collection_id,source_key,recorded_at,kind,actor,agent_session,administrative,details)
        SELECT id,source,instant,kind,actor,session,admin,details
        FROM jsonb_to_record($1) AS r(id text,source text,instant timestamptz,kind text,actor text,session text,admin boolean,details jsonb)
        ON CONFLICT (collection_id,source_key) DO NOTHING RETURNING collection_id, recorded_at
      )
      UPDATE hanmoto.collections c SET updated_at=greatest(c.updated_at,i.recorded_at)
      FROM inserted i WHERE c.collection_id=i.collection_id
      """
      (Enc.param (Enc.nonNullable Enc.jsonb))
      ((> 0) <$> Dec.rowsAffected)

readCollectionActivityPage :: (Store :> es) => CollectionId -> PageRequest -> Either CursorError (Eff es (Connection CollectionActivityRow))
readCollectionActivityPage c page = runTransaction . Tx.statement () <$> paginate sortSpec page query decoder
  where
    sortSpec = SortSpec (KeyColumn "recorded_at" Desc (.entry.recordedAt) timestamptzKey :| [KeyColumn "activity_id" Asc (.activityId) int8Key])
    query = "SELECT activity_id,source_key,recorded_at,kind,actor,agent_session,administrative,details FROM hanmoto.collection_activity WHERE collection_id=" <> Snippet.param (KindID.toText c)
    column :: Dec.Value a -> Dec.Row a
    column = Dec.column . Dec.nonNullable
    decoder = CollectionActivityRow <$> column Dec.int8 <*> (CollectionActivityRecord c <$> column Dec.text <*> column Dec.timestamptz <*> column (Dec.refine parseKind Dec.text) <*> column Dec.text <*> Dec.column (Dec.nullable Dec.text) <*> column Dec.bool <*> column Dec.jsonb)

eraseCollectionActivity :: CollectionId -> Tx.Transaction ()
eraseCollectionActivity c = Tx.statement (KindID.toText c) $ preparable "DELETE FROM hanmoto.collection_activity WHERE collection_id=$1" (Enc.param (Enc.nonNullable Enc.text)) Dec.noResult
