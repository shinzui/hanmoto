{-# LANGUAGE MultilineStrings #-}

-- | The public @hanmoto.v1@ publication facts, their commit-ordered log and
-- the optional relay into Keiro's outbox.
--
-- A fact is published to @hanmoto.publications.v1@, keyed by publication so
-- consumers can keep per-publication order. Payloads carry identities and
-- facts only. They never carry titles, descriptions, share notes, label names,
-- withdrawal reasons, authored bytes, canonical text, grants or guest tokens:
-- that data stays erasable inside Hanmoto and readers fetch it with their own
-- authority.
--
-- Every fact is appended to the commit-ordered @hanmoto.public_facts@ log in
-- the transaction that commits it. The HTTP event feed pages that log. Kafka is
-- optional: the worker relays the log into Keiro's outbox one fact per
-- transaction, so a deployment without a broker never accumulates outbox rows.
-- Publication facts keep Keiro's deterministic producer identity derived from
-- the event ID; share facts use an identity derived from the share and kind.
module Hanmoto.Integration.Events
  ( PublicFact (..),
    ShareFactKind (..),
    integrationSource,
    publicationsDestination,
    publicEventTypes,
    publicationProducer,
    publicationFact,
    shareFact,
    factPayload,
    factDraft,
    FactIdentity (..),
    FactRow (..),
    publicationFactIdentity,
    shareFactIdentity,
    shareMessageIdentity,
    appendFactTx,
    relayNextFactTx,
    readFactPage,
    pruneFactsTx,
  )
where

import Control.Monad (when)
import Data.Aeson (Value, object, (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Types (Pair)
import Data.ByteString.Lazy qualified as Lazy
import Data.Functor.Contravariant ((>$<))
import Data.Int (Int32, Int64)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Time (UTCTime)
import Data.UUID qualified as UUID
import Data.UUID.V5 qualified as V5
import Effectful (Eff, (:>))
import Hanmoto.Generated.Nominals (labelIdText)
import Hanmoto.Publication.EventFields (AgentSession (..), ReplacementRevision (..))
import Hanmoto.Publication.Generated.Domain qualified as Domain
import Hanmoto.Publication.Identity (revisionIdText)
import Hanmoto.Publication.Revision
import Hasql.Decoders qualified as Dec
import Hasql.DynamicStatements.Snippet qualified as Snippet
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Keiro.Integration.Event (IntegrationContentType (ApplicationJson))
import Keiro.Outbox
  ( IntegrationEventDraft (..),
    IntegrationProducer (..),
    OutboxId (..),
    ProducerEventKey (..),
    ProducerIdentity (..),
    deriveProducerIdentity,
    draftToEvent,
    enqueueIntegrationEventTx,
  )
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)
import Kiroku.Store.Types (EventId (..), GlobalPosition (..), RecordedEvent (..))
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Hasql (KeyColumn (..), SortDirection (..), SortSpec (..), int8Key, paginate)

-- | One public fact before it becomes an integration event.
data PublicFact = PublicFact
  { eventType :: !Text,
    publication :: !Text,
    actor :: !Text,
    agentSession :: !(Maybe Text),
    occurredAt :: !UTCTime,
    details :: ![Pair]
  }

data ShareFactKind = ShareCreatedFact | ShareRevokedFact
  deriving stock (Eq, Show)

integrationSource :: Text
integrationSource = "hanmoto"

publicationsDestination :: Text
publicationsDestination = "hanmoto.publications.v1"

-- | Every event type of the @hanmoto.v1@ family.
publicEventTypes :: [Text]
publicEventTypes =
  [ "PublicationCreated",
    "PublicationRetitled",
    "PublicationProjectAssociated",
    "PublicationProjectDissociated",
    "RevisionPublished",
    "CurrentRevisionChanged",
    "RevisionLabelled",
    "RevisionWithdrawn",
    "ShareLinkCreated",
    "ShareLinkRevoked",
    "PublicationArchived",
    "PublicationRestored",
    "PublicationErased"
  ]

-- | Freeze this tuple: renaming the source or name changes every message ID.
publicationProducer :: IntegrationProducer ()
publicationProducer =
  IntegrationProducer
    { name = "hanmoto.publication-facts",
      source = integrationSource,
      messageIdPrefix = "hanmoto",
      -- Facts are mapped where the event commits, with its private context.
      mapEvent = \_ _ -> Nothing
    }

-- | The public fact for one committed publication event, if it has one.
-- Ownership transfers are role audit, not public facts.
publicationFact ::
  Text ->
  CommandActor ->
  PublicationMutation ->
  Maybe ProjectAssociation ->
  Domain.PublicationEvent ->
  PublicationState ->
  Maybe PublicFact
publicationFact publicationKey author mutation before event after = case event of
  Domain.PublicationCreated fields -> fact "PublicationCreated" fields.timestamp ["owner" .= fields.owner]
  Domain.PublicationRetitled fields -> fact "PublicationRetitled" fields.timestamp []
  Domain.PublicationOwnershipTransferred _ -> Nothing
  Domain.RevisionPublished fields ->
    let AgentSession session = fields.agentSession
     in Just
          ( PublicFact "RevisionPublished" publicationKey fields.actor session fields.timestamp $
              revision fields.revisionId
                <> [ "manifestDigest" .= ("sha256:" <> fields.contentDigest),
                     "setCurrent" .= fields.setCurrent
                   ]
                <> current
          )
  Domain.CurrentRevisionChanged fields -> fact "CurrentRevisionChanged" fields.timestamp (revision fields.revisionId)
  Domain.RevisionLabelled fields ->
    fact "RevisionLabelled" fields.timestamp (revision fields.revisionId <> ["label" .= labelIdText fields.labelId])
  Domain.RevisionWithdrawn fields ->
    let ReplacementRevision replacement = fields.replacement
     in fact "RevisionWithdrawn" fields.timestamp $
          revision fields.revisionId <> ["replacement" .= revisionIdText value | Just value <- [replacement]] <> current
  Domain.PublicationArchived fields -> fact "PublicationArchived" fields.timestamp []
  Domain.PublicationRestored fields -> fact "PublicationRestored" fields.timestamp []
  Domain.PublicationErased fields -> fact "PublicationErased" fields.timestamp []
  Domain.PublicationAssociated fields -> case mutation of
    AssociateProject _ requested ->
      fact "PublicationProjectAssociated" fields.timestamp $
        association requested
          <> ["moriUri" .= publicationMoriUri requested Nothing]
          <> ["previous" .= object (association old) | Just old <- [before], old /= requested]
    _ -> Nothing
  Domain.PublicationDissociated fields -> case before of
    Just old -> fact "PublicationProjectDissociated" fields.timestamp (association old)
    Nothing -> Nothing
  where
    fact name at extra = Just (PublicFact name publicationKey author.principal author.agentSession at extra)
    revision identifier =
      ["revision" .= revisionIdText identifier]
        <> ["sequence" .= (record.sequence :: Int64) | Just record <- [lookupRevision after identifier]]
    current = ["current" .= fmap revisionIdText after.current]
    association value = ["project" .= value.project, "slug" .= value.slug]

-- | A share fact. A link without a pinned revision follows current.
shareFact :: ShareFactKind -> Text -> Text -> Text -> UTCTime -> Maybe Text -> Text -> UTCTime -> PublicFact
shareFact kind share publicationKey author at revision audience expiresAt =
  PublicFact name publicationKey author Nothing at $
    [ "share" .= share,
      "audience" .= audience,
      "revision" .= revision,
      "followCurrent" .= (revision == Nothing),
      "expiresAt" .= expiresAt
    ]
  where
    name = case kind of
      ShareCreatedFact -> "ShareLinkCreated"
      ShareRevokedFact -> "ShareLinkRevoked"

factPayload :: PublicFact -> Value
factPayload value =
  object $
    [ "publication" .= value.publication,
      "actor" .= value.actor,
      "occurredAt" .= value.occurredAt
    ]
      <> ["agentSession" .= session | Just session <- [value.agentSession]]
      <> value.details

factDraft :: PublicFact -> IntegrationEventDraft
factDraft value =
  IntegrationEventDraft
    { destination = publicationsDestination,
      key = Just value.publication,
      eventType = value.eventType,
      schemaVersion = 1,
      contentType = ApplicationJson,
      schemaReference = Nothing,
      sourceEventId = Nothing,
      sourceGlobalPosition = Nothing,
      payloadBytes = Lazy.toStrict (Json.encode (factPayload value)),
      occurredAt = value.occurredAt,
      causationId = Nothing,
      correlationId = Nothing,
      traceContext = Nothing,
      attributes = Nothing
    }

-- | The message and outbox identity a fact keeps on every carrier, with the
-- private event that caused it.
data FactIdentity = FactIdentity
  { messageId :: !Text,
    outboxId :: !OutboxId,
    sourceEventId :: !(Maybe EventId),
    sourceGlobalPosition :: !(Maybe GlobalPosition)
  }

-- | The identity Keiro's producer path derives from the committed event, so
-- a replay of the same event keeps its message ID.
publicationFactIdentity :: RecordedEvent -> FactIdentity
publicationFactIdentity recorded =
  FactIdentity identity.messageId identity.outboxId (Just recorded.eventId) (Just recorded.globalPosition)
  where
    identity = deriveProducerIdentity publicationProducer (ProducerEventKey recorded.eventId 0)

shareFactIdentity :: ShareFactKind -> Text -> FactIdentity
shareFactIdentity kind share =
  let (outboxId, messageId) = shareMessageIdentity kind share
   in FactIdentity messageId outboxId Nothing Nothing

-- | The stable outbox and message identity of one share fact.
shareMessageIdentity :: ShareFactKind -> Text -> (OutboxId, Text)
shareMessageIdentity kind share = (OutboxId identity, "hanmoto_share_v1_" <> UUID.toText identity)
  where
    identity = V5.generateNamed namespace (Lazy.unpack (Lazy.fromStrict (encodeUtf8 (share <> "/" <> label))))
    label = case kind of
      ShareCreatedFact -> "created"
      ShareRevokedFact -> "revoked"
    namespace = V5.generateNamed V5.namespaceURL (Lazy.unpack "https://hanmoto/integration/share-facts")

-- | Append a fact in the transaction that commits it. The advisory lock makes
-- positions follow commit order. Erasure first removes the publication's
-- earlier facts, so only its PublicationErased fact remains.
appendFactTx :: FactIdentity -> PublicFact -> Tx.Transaction ()
appendFactTx identity value = do
  Tx.statement () $
    preparable "SELECT pg_advisory_xact_lock(hashtextextended('hanmoto.public_facts', 0))" Enc.noParams Dec.noResult
  when (value.eventType == "PublicationErased") $
    Tx.statement value.publication $
      preparable "DELETE FROM hanmoto.public_facts WHERE publication_id = $1" (Enc.param (Enc.nonNullable Enc.text)) Dec.noResult
  Tx.statement
    ( object
        [ "message" .= identity.messageId,
          "outbox" .= UUID.toText (unOutboxId identity.outboxId),
          "publication" .= value.publication,
          "type" .= value.eventType,
          "event" .= fmap (\(EventId uuid) -> UUID.toText uuid) identity.sourceEventId,
          "global" .= fmap (\(GlobalPosition position) -> position) identity.sourceGlobalPosition,
          "occurred" .= value.occurredAt,
          "payload" .= decodeUtf8 (Lazy.toStrict (Json.encode (factPayload value)))
        ]
    )
    $ preparable
      """
      INSERT INTO hanmoto.public_facts
        (message_id, outbox_id, publication_id, event_type, schema_version,
         source_event_id, source_global_position, occurred_at, payload)
      SELECT message, outbox::uuid, publication, type, 1, event::uuid, global, occurred, payload
      FROM jsonb_to_record($1) AS fact(message text, outbox text, publication text, type text,
        event text, global bigint, occurred timestamptz, payload text)
      ON CONFLICT (message_id) DO NOTHING
      """
      (Enc.param (Enc.nonNullable Enc.jsonb))
      Dec.noResult

data FactRow = FactRow
  { position :: !Int64,
    messageId :: !Text,
    outboxId :: !UUID.UUID,
    publication :: !Text,
    eventType :: !Text,
    schemaVersion :: !Int32,
    sourceEventId :: !(Maybe UUID.UUID),
    sourceGlobalPosition :: !(Maybe Int64),
    occurredAt :: !UTCTime,
    payload :: !Text
  }

factColumns :: Text
factColumns =
  "SELECT position, message_id, outbox_id, publication_id, event_type, schema_version, source_event_id, source_global_position, occurred_at, payload FROM hanmoto.public_facts"

factDecoder :: Dec.Row FactRow
factDecoder =
  FactRow
    <$> column Dec.int8
    <*> column Dec.text
    <*> column Dec.uuid
    <*> column Dec.text
    <*> column Dec.text
    <*> column Dec.int4
    <*> Dec.column (Dec.nullable Dec.uuid)
    <*> Dec.column (Dec.nullable Dec.int8)
    <*> column Dec.timestamptz
    <*> column Dec.text

-- | Copy the next fact after the relay's checkpoint into Keiro's outbox and
-- advance the checkpoint in the same transaction. One fact per transaction
-- keeps each outbox row's transaction start later than its predecessor's,
-- which is the order Keiro's per-key claim uses.
relayNextFactTx :: Text -> Tx.Transaction Bool
relayNextFactTx relay = do
  Tx.statement relay $
    preparable
      "INSERT INTO hanmoto.public_fact_relays (relay, position) VALUES ($1, 0) ON CONFLICT (relay) DO NOTHING"
      (Enc.param (Enc.nonNullable Enc.text))
      Dec.noResult
  next <-
    Tx.statement relay $
      preparable
        ( factColumns
            <> " WHERE position > (SELECT position FROM hanmoto.public_fact_relays WHERE relay = $1 FOR UPDATE)"
            <> " ORDER BY position LIMIT 1"
        )
        (Enc.param (Enc.nonNullable Enc.text))
        (Dec.rowMaybe factDecoder)
  case next of
    Nothing -> pure False
    Just row -> do
      enqueueIntegrationEventTx (OutboxId row.outboxId) (draftToEvent integrationSource row.messageId (rowDraft row))
      Tx.statement (relay, row.position) $
        preparable
          "UPDATE hanmoto.public_fact_relays SET position = $2 WHERE relay = $1"
          ((fst >$< Enc.param (Enc.nonNullable Enc.text)) <> (snd >$< Enc.param (Enc.nonNullable Enc.int8)))
          Dec.noResult
      pure True
  where
    rowDraft row =
      IntegrationEventDraft
        { destination = publicationsDestination,
          key = Just row.publication,
          eventType = row.eventType,
          schemaVersion = fromIntegral row.schemaVersion,
          contentType = ApplicationJson,
          schemaReference = Nothing,
          sourceEventId = EventId <$> row.sourceEventId,
          sourceGlobalPosition = GlobalPosition <$> row.sourceGlobalPosition,
          payloadBytes = encodeUtf8 row.payload,
          occurredAt = row.occurredAt,
          causationId = Nothing,
          correlationId = Nothing,
          traceContext = Nothing,
          attributes = Nothing
        }

-- | Page facts in commit order, optionally only the named event types.
readFactPage :: (Store :> es) => [Text] -> PageRequest -> Either CursorError (Eff es (Connection FactRow))
readFactPage types page =
  runTransaction . Tx.statement () <$> paginate sortSpec page query factDecoder
  where
    sortSpec = SortSpec (KeyColumn "position" Asc (.position) int8Key :| [])
    query =
      Snippet.sql factColumns
        <> case types of
          [] -> mempty
          _ ->
            " WHERE event_type = ANY ("
              <> Snippet.encoderAndParam (Enc.nonNullable (Enc.array (Enc.dimension foldl' (Enc.element (Enc.nonNullable Enc.text))))) types
              <> ")"

-- | Delete facts recorded before the cutoff that every relay has copied.
pruneFactsTx :: UTCTime -> Tx.Transaction Int64
pruneFactsTx cutoff =
  Tx.statement cutoff $
    preparable
      """
      WITH removed AS (
        DELETE FROM hanmoto.public_facts
        WHERE recorded_at < $1
          AND position <= COALESCE((SELECT min(position) FROM hanmoto.public_fact_relays), position)
        RETURNING 1
      )
      SELECT count(*) FROM removed
      """
      (Enc.param (Enc.nonNullable Enc.timestamptz))
      (Dec.singleRow (column Dec.int8))

column :: Dec.Value a -> Dec.Row a
column = Dec.column . Dec.nonNullable
