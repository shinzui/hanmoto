{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Publication.Activity
  ( ActivityKind (..),
    kindText,
    parseKind,
    ActivityRecord (..),
    ActivityRow (..),
    recordActivity,
    recordViewGrantActivity,
    eraseActivity,
    eventActivity,
    readActivityPage,
    backfillRelatedActivity,
  )
where

import Data.Aeson (FromJSON (..), ToJSON (..), Value, object, withText, (.=))
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (find)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hanmoto.Publication.EventFields (AgentSession (..), ReplacementRevision (..))
import Hanmoto.Publication.Generated.Domain qualified as Domain
import Hanmoto.Publication.Identity (PublicationId, revisionIdText)
import Hanmoto.Publication.Revision (ProjectAssociation (..), PublicationMetadata (title), PublicationMutation (..), PublicationState (revisions), RevisionRecord (sequence))
import Hasql.Decoders qualified as Dec
import Hasql.DynamicStatements.Snippet qualified as Snippet
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Hasql (KeyColumn (..), SortDirection (..), SortSpec (..), int8Key, paginate, timestamptzKey)

data ActivityKind
  = Created
  | Retitled
  | RevisionPublished
  | CurrentMoved
  | LabelSet
  | RevisionWithdrawn
  | Archived
  | Restored
  | OwnerTransferred
  | RoleChanged
  | ShareCreated
  | ShareRevoked
  | Erased
  | ViewGranted
  | Associated
  | Dissociated
  | AnalyticsChanged
  | CollectionChanged
  deriving stock (Eq, Show, Bounded, Enum)

kindText :: ActivityKind -> Text
kindText = \case
  Created -> "created"
  Retitled -> "retitled"
  RevisionPublished -> "revision_published"
  CurrentMoved -> "current_moved"
  LabelSet -> "label_set"
  RevisionWithdrawn -> "revision_withdrawn"
  Archived -> "archived"
  Restored -> "restored"
  OwnerTransferred -> "owner_transferred"
  RoleChanged -> "role_changed"
  ShareCreated -> "share_created"
  ShareRevoked -> "share_revoked"
  Erased -> "erased"
  ViewGranted -> "view_granted"
  Associated -> "associated"
  Dissociated -> "dissociated"
  CollectionChanged -> "collection_changed"
  AnalyticsChanged -> "analytics_changed"

parseKind :: Text -> Maybe ActivityKind
parseKind name = find ((== name) . kindText) [minBound .. maxBound]

instance ToJSON ActivityKind where
  toJSON = toJSON . kindText

instance FromJSON ActivityKind where
  parseJSON = withText "ActivityKind" (maybe (fail "Unknown activity kind") pure . parseKind)

data ActivityRecord = ActivityRecord
  { publication :: !Text,
    sourceKey :: !Text,
    recordedAt :: !UTCTime,
    kind :: !ActivityKind,
    actor :: !Text,
    agentSession :: !(Maybe Text),
    revisionId :: !(Maybe Text),
    revisionSequence :: !(Maybe Int64),
    administrative :: !Bool,
    details :: !Value
  }

data ActivityRow = ActivityRow
  { activityId :: !Int64,
    entry :: !ActivityRecord
  }

recordActivity :: ActivityRecord -> Tx.Transaction Bool
recordActivity record = do
  inserted <- Tx.statement payload statement
  pure (maybe False (const True) inserted)
  where
    payload =
      object
        [ "publication" .= record.publication,
          "source" .= record.sourceKey,
          "recorded" .= record.recordedAt,
          "kind" .= record.kind,
          "actor" .= record.actor,
          "session" .= record.agentSession,
          "revision" .= record.revisionId,
          "sequence" .= record.revisionSequence,
          "administrative" .= record.administrative,
          "details" .= record.details
        ]
    statement =
      preparable
        """
        INSERT INTO hanmoto.publication_activity
          (publication_id, source_key, recorded_at, kind, actor, agent_session, revision_id, revision_sequence, administrative, details)
        SELECT publication, source, recorded, kind, actor, session, revision, sequence, administrative, details
        FROM jsonb_to_record($1) AS entry(publication text, source text, recorded timestamptz,
          kind text, actor text, session text, revision text, sequence bigint, administrative boolean, details jsonb)
        ON CONFLICT (publication_id, source_key) DO NOTHING
        RETURNING activity_id
        """
        (Enc.param (Enc.nonNullable Enc.jsonb))
        (Dec.rowMaybe (column Dec.int8))

-- Serialize with projection updates so a late grant cannot add activity
-- after its publication was archived or erased.
recordViewGrantActivity :: ActivityRecord -> Tx.Transaction Bool
recordViewGrantActivity record = do
  active <-
    Tx.statement record.publication $
      preparable
        """
        SELECT state->>'status' = 'Active' FROM hanmoto.publication_state
        WHERE publication_id = $1 FOR UPDATE
        """
        (Enc.param (Enc.nonNullable Enc.text))
        (Dec.rowMaybe (column Dec.bool))
  case active of
    Just True -> recordActivity record
    _ -> pure False

eraseActivity :: Text -> Tx.Transaction ()
eraseActivity publication =
  Tx.statement publication $
    preparable "DELETE FROM hanmoto.publication_activity WHERE publication_id = $1" (Enc.param (Enc.nonNullable Enc.text)) Dec.noResult

eventActivity :: Text -> Int64 -> Maybe PublicationMutation -> PublicationState -> Domain.PublicationEvent -> ActivityRecord
eventActivity publication version mutation state = \case
  Domain.PublicationCreated fields ->
    base Created fields.actor fields.timestamp
  Domain.PublicationRetitled fields ->
    (base Retitled fields.actor fields.timestamp)
      { details = object ["title" .= value.title | Just (RetitlePublication value) <- [mutation]]
      }
  Domain.RevisionPublished fields ->
    let AgentSession session = fields.agentSession
     in (withRevision RevisionPublished fields.actor fields.timestamp fields.revisionId)
          { agentSession = session,
            details = object ["setCurrent" .= fields.setCurrent]
          }
  Domain.CurrentRevisionChanged fields ->
    withRevision CurrentMoved fields.actor fields.timestamp fields.revisionId
  Domain.RevisionLabelled fields ->
    (withRevision LabelSet fields.actor fields.timestamp fields.revisionId)
      { details = object ["label" .= name | Just (SetRevisionLabel name _) <- [mutation]]
      }
  Domain.RevisionWithdrawn fields ->
    let ReplacementRevision replacement = fields.replacement
        reason = ["reason" .= text | Just (WithdrawRevision _ text _) <- [mutation]]
     in (withRevision RevisionWithdrawn fields.actor fields.timestamp fields.revisionId)
          { details = object (reason <> ["replacement" .= revisionIdText value | Just value <- [replacement]])
          }
  Domain.PublicationArchived fields ->
    base Archived fields.actor fields.timestamp
  Domain.PublicationRestored fields ->
    base Restored fields.actor fields.timestamp
  Domain.PublicationOwnershipTransferred fields ->
    (base OwnerTransferred fields.actor fields.timestamp) {details = object ["owner" .= fields.owner]}
  Domain.PublicationErased fields ->
    base Erased fields.actor fields.timestamp
  Domain.PublicationAssociated fields ->
    (base Associated fields.actor fields.timestamp)
      { details = object (concat [associationDetails value | Just (AssociateProject _ value) <- [mutation]])
      }
  Domain.PublicationDissociated fields ->
    (base Dissociated fields.actor fields.timestamp)
      { details = object (concat [associationDetails value | Just (DissociateProject (Just value)) <- [mutation]])
      }
  where
    associationDetails value = ["project" .= value.project, "slug" .= value.slug]
    source = "event:" <> Text.pack (show version)
    base kind actor timestamp = ActivityRecord publication source timestamp kind actor Nothing Nothing Nothing False (object [])
    withRevision kind actor timestamp revision =
      let key = revisionIdText revision
       in (base kind actor timestamp)
            { revisionId = Just key,
              revisionSequence = (.sequence) <$> Map.lookup key state.revisions
            }

-- Related facts have their own stable keys and stay recoverable from the
-- share facts and completed role journal of a live publication.
backfillRelatedActivity :: Text -> Tx.Transaction Int64
backfillRelatedActivity publication =
  Tx.statement publication $
    preparable
      """
      WITH inserted AS (
        INSERT INTO hanmoto.publication_activity
          (publication_id, source_key, recorded_at, kind, actor, agent_session, revision_id, administrative, details)
        SELECT publication_id, 'share:' || sequence, recorded_at,
               CASE kind WHEN 'created' THEN 'share_created' ELSE 'share_revoked' END,
               actor, NULL, revision_id, false,
               jsonb_build_object('share', share_id, 'audience', audience, 'expiresAt', expires_at)
        FROM hanmoto.share_facts WHERE publication_id = $1
        UNION ALL
        SELECT publication_id, 'role:' || actor || ':' || operation_key, created_at,
               'role_changed', actor, intent->>'session', NULL, COALESCE((intent->>'administrative')::boolean, false),
               jsonb_build_object('changes', intent->'relations')
        FROM hanmoto.publication_role_intents
        WHERE publication_id = $1 AND result IS NOT NULL AND intent->>'owner' IS NULL
          AND jsonb_array_length(intent->'relations') > 0
          AND NOT EXISTS (SELECT FROM jsonb_array_elements(intent->'relations') rel
                          WHERE rel->>'tag' IN ('JoinCollection','LeaveCollection'))
        ON CONFLICT (publication_id, source_key) DO NOTHING
        RETURNING activity_id
      )
      SELECT count(*) FROM inserted
      """
      (Enc.param (Enc.nonNullable Enc.text))
      (Dec.singleRow (column Dec.int8))

readActivityPage :: (Store :> es) => PublicationId -> [ActivityKind] -> PageRequest -> Either CursorError (Eff es (Connection ActivityRow))
readActivityPage publication kinds page =
  runTransaction . Tx.statement () <$> paginate sortSpec page query decoder
  where
    sortSpec =
      SortSpec (KeyColumn "recorded_at" Desc (\row -> row.entry.recordedAt) timestamptzKey :| [KeyColumn "activity_id" Asc (.activityId) int8Key])
    query =
      """
      SELECT activity_id, publication_id, source_key, recorded_at, kind, actor,
             agent_session, revision_id, revision_sequence, administrative, details
      FROM hanmoto.publication_activity
      WHERE publication_id =
      """
        <> " "
        <> Snippet.param (KindID.toText publication)
        <> case kinds of
          [] -> mempty
          _ ->
            " AND kind = ANY ("
              <> Snippet.encoderAndParam (Enc.nonNullable (Enc.array (Enc.dimension foldl' (Enc.element (Enc.nonNullable Enc.text))))) (map kindText kinds)
              <> ")"
    decoder =
      ActivityRow
        <$> column Dec.int8
        <*> ( ActivityRecord
                <$> column Dec.text
                <*> column Dec.text
                <*> column Dec.timestamptz
                <*> column (Dec.refine (maybe (Left "Unknown activity kind") Right . parseKind) Dec.text)
                <*> column Dec.text
                <*> Dec.column (Dec.nullable Dec.text)
                <*> Dec.column (Dec.nullable Dec.text)
                <*> Dec.column (Dec.nullable Dec.int8)
                <*> column Dec.bool
                <*> column Dec.jsonb
            )

column :: Dec.Value a -> Dec.Row a
column = Dec.column . Dec.nonNullable
