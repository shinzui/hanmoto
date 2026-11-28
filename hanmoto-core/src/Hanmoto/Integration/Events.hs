-- | The public @hanmoto.v1@ publication facts and their outbox enqueue.
--
-- A fact is published to @hanmoto.publications.v1@, keyed by publication so
-- consumers can keep per-publication order. Payloads carry identities and
-- facts only. They never carry titles, descriptions, share notes, label names,
-- withdrawal reasons, authored bytes, canonical text, grants or guest tokens:
-- that data stays erasable inside Hanmoto and readers fetch it with their own
-- authority.
--
-- Publication facts are enqueued in the transaction that commits their private
-- event, under Keiro's deterministic producer identity derived from the event
-- ID. Share facts are enqueued in the transaction that records the share fact,
-- under an identity derived from the share and fact kind.
module Hanmoto.Integration.Events
  ( PublicFact (..),
    ShareFactKind (..),
    integrationSource,
    publicationsDestination,
    publicationProducer,
    publicationFact,
    shareFact,
    factPayload,
    factDraft,
    enqueuePublicationFact,
    enqueueShareFact,
    shareMessageIdentity,
  )
where

import Data.Aeson (Value, object, (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Types (Pair)
import Data.ByteString.Lazy qualified as Lazy
import Data.Int (Int64)
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Data.Time (UTCTime)
import Data.UUID qualified as UUID
import Data.UUID.V5 qualified as V5
import Hanmoto.Generated.Nominals (labelIdText)
import Hanmoto.Publication.EventFields (AgentSession (..), ReplacementRevision (..))
import Hanmoto.Publication.Generated.Domain qualified as Domain
import Hanmoto.Publication.Identity (revisionIdText)
import Hanmoto.Publication.Revision
import Hasql.Transaction qualified as Tx
import Keiro.Integration.Event (IntegrationContentType (ApplicationJson))
import Keiro.Outbox
  ( IntegrationEventDraft (..),
    IntegrationProducer (..),
    OutboxId (..),
    ProducerEnqueueOutcome,
    draftToEvent,
    enqueueIntegrationEventTx,
    enqueueProducerEventTx,
  )
import Kiroku.Store.Types (RecordedEvent)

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

-- | Enqueue in the event's own transaction. A replay of the same event yields
-- the same message ID; a different mapping reports an identity conflict.
enqueuePublicationFact :: RecordedEvent -> PublicFact -> Tx.Transaction ProducerEnqueueOutcome
enqueuePublicationFact recorded value = enqueueProducerEventTx publicationProducer recorded 0 (factDraft value)

-- | The stable outbox and message identity of one share fact.
shareMessageIdentity :: ShareFactKind -> Text -> (OutboxId, Text)
shareMessageIdentity kind share = (OutboxId identity, "hanmoto_share_v1_" <> UUID.toText identity)
  where
    identity = V5.generateNamed namespace (Lazy.unpack (Lazy.fromStrict (encodeUtf8 (share <> "/" <> label))))
    label = case kind of
      ShareCreatedFact -> "created"
      ShareRevokedFact -> "revoked"
    namespace = V5.generateNamed V5.namespaceURL (Lazy.unpack "https://hanmoto/integration/share-facts")

-- | Enqueue in the transaction that records the share fact, which happens once
-- per share and kind.
enqueueShareFact :: ShareFactKind -> Text -> PublicFact -> Tx.Transaction ()
enqueueShareFact kind share value =
  let (outboxId, messageId) = shareMessageIdentity kind share
   in enqueueIntegrationEventTx outboxId (draftToEvent integrationSource messageId (factDraft value))
