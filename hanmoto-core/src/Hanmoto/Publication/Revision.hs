{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Publication.Revision
  ( PublicationStatus (..),
    PublicationState (..),
    RevisionRecord (..),
    PublicationMetadata (..),
    RevisionMetadata (..),
    ExpectedCurrent (..),
    VerifiedRevision (..),
    OperationKey,
    operationKey,
    operationKeyText,
    CommandActor (..),
    PublicationMutation (..),
    PublicationFailure (..),
    PublicationResult (..),
    ProjectAssociation (..),
    projectAssociation,
    validSlug,
    projectSegments,
    publicationMoriUri,
    projectEvent,
    lookupRevision,
  )
where

import Data.Aeson (FromJSON, ToJSON, Value)
import Data.Char (isAsciiLower, isControl, isDigit)
import Data.Int (Int64)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Hanmoto.Generated.Nominals (labelIdText)
import Hanmoto.Publication.EventFields
import Hanmoto.Publication.Generated.Domain
import Hanmoto.Publication.Identity (RevisionId, revisionIdText)
import Hanmoto.Publication.Manifest (Manifest)

data PublicationStatus = Active | Archived | Erased
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)

data RevisionRecord = RevisionRecord
  { revisionId :: !RevisionId,
    sequence :: !Int64,
    digest :: !Text,
    blobs :: ![Text],
    author :: !Text,
    agentSession :: !(Maybe Text),
    publishedAt :: !UTCTime,
    withdrawnAt :: !(Maybe UTCTime)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)

data PublicationState = PublicationState
  { status :: !PublicationStatus,
    owner :: !(Maybe Text),
    current :: !(Maybe RevisionId),
    lastSequence :: !Int64,
    revisions :: !(Map Text RevisionRecord),
    labels :: !(Map Text RevisionId),
    lastActor :: !Text,
    lastChangedAt :: !UTCTime
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)

data PublicationMetadata = PublicationMetadata
  { title :: !Text,
    description :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)

data RevisionMetadata = RevisionMetadata
  { message :: !(Maybe Text),
    provenance :: !(Maybe Value)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)

data ExpectedCurrent = AnyCurrent | ExpectCurrent !(Maybe RevisionId)
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON)

-- | Storage must verify and promote these exact manifest bytes before submitting
-- the intent. The preallocated ID identifies the generation-bound manifest.
data VerifiedRevision = VerifiedRevision
  { revisionId :: !RevisionId,
    manifest :: !Manifest
  }
  deriving stock (Eq, Show)

newtype OperationKey = OperationKey Text
  deriving stock (Eq, Show)

operationKey :: Text -> Maybe OperationKey
operationKey key
  | Text.null (Text.strip key) || Text.length key > 256 || Text.any isControl key = Nothing
  | otherwise = Just (OperationKey key)

operationKeyText :: OperationKey -> Text
operationKeyText (OperationKey value) = value

data CommandActor = CommandActor
  { principal :: !Text,
    agentSession :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON)

-- | One publication's place in one canonical Mori project, such as
-- @mori://shinzui/kikan@ with the slug @cross-team-initiatives@.
data ProjectAssociation = ProjectAssociation
  { project :: !Text,
    slug :: !Text
  }
  deriving stock (Eq, Ord, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)

-- | Accept a canonical project identity and a slug, or reject either.
projectAssociation :: Text -> Text -> Maybe ProjectAssociation
projectAssociation project slug = do
  _ <- projectSegments project
  if validSlug slug then Just (ProjectAssociation project slug) else Nothing

-- | The namespace and name of a project-level Mori URI with no artifact path.
projectSegments :: Text -> Maybe (Text, Text)
projectSegments project = do
  rest <- Text.stripPrefix "mori://" project
  case Text.splitOn "/" rest of
    [namespace, name] | segment namespace && segment name -> Just (namespace, name)
    _ -> Nothing
  where
    segment value =
      not (Text.null value)
        && Text.length value <= 128
        && Text.all (\c -> isAsciiLower c || isDigit c || c `elem` ("-_." :: String)) value

-- | Lowercase ASCII letters and digits separated by single hyphens, at most 96
-- characters. This is a subset of any URI path segment Mori can render.
validSlug :: Text -> Bool
validSlug slug =
  not (Text.null slug)
    && Text.length slug <= 96
    && all (\part -> not (Text.null part) && Text.all (\c -> isAsciiLower c || isDigit c) part) (Text.splitOn "-" slug)

-- | Render the IR-74 grammar: @<project>/publications/<slug>@, optionally pinned
-- with @/revisions/<n>@.
publicationMoriUri :: ProjectAssociation -> Maybe Int64 -> Text
publicationMoriUri association pinned =
  association.project <> "/publications/" <> association.slug <> foldMap (\n -> "/revisions/" <> Text.pack (show n)) pinned

data PublicationMutation
  = CreatePublication !Text !PublicationMetadata
  | RetitlePublication !PublicationMetadata
  | TransferPublicationOwner !Text
  | PublishRevision !VerifiedRevision !RevisionMetadata !ExpectedCurrent !Bool
  | SetCurrentRevision !RevisionId !ExpectedCurrent
  | SetRevisionLabel !Text !RevisionId
  | WithdrawRevision !RevisionId !Text !(Maybe RevisionId)
  | ArchivePublication
  | RestorePublication
  | ErasePublication
  | -- | The association the caller authorized against, then the requested one.
    AssociateProject !(Maybe ProjectAssociation) !ProjectAssociation
  | DissociateProject !(Maybe ProjectAssociation)
  deriving stock (Eq, Show)

data PublicationFailure
  = PublicationMissing
  | PublicationAlreadyExists
  | InvalidLifecycle !PublicationStatus
  | CurrentConflict !(Maybe RevisionId)
  | InvalidRevision !RevisionId
  | RevisionAlreadyExists !RevisionId
  | InvalidReplacement
  | InvalidMetadata
  | SequenceExhausted
  | OperationKeyConflict
  | ConcurrentWrite
  | PublicationStreamFailure
  | SlugTaken
  | AssociationChanged !(Maybe ProjectAssociation)
  deriving stock (Eq, Show)

data PublicationResult = PublicationResult
  { resultRevision :: !(Maybe RevisionId),
    resultSequence :: !(Maybe Int64),
    resultCurrent :: !(Maybe RevisionId),
    changed :: !Bool
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)

lookupRevision :: PublicationState -> RevisionId -> Maybe RevisionRecord
lookupRevision state revision = Map.lookup (revisionIdText revision) state.revisions

projectEvent :: Maybe PublicationState -> PublicationEvent -> Maybe PublicationState
projectEvent _ (PublicationCreated event) =
  Just (PublicationState Active (Just event.owner) Nothing 0 Map.empty Map.empty event.actor event.timestamp)
projectEvent previous event = do
  state <- previous
  pure $ case event of
    PublicationRetitled fields -> touched fields.actor fields.timestamp state
    PublicationOwnershipTransferred fields -> touched fields.actor fields.timestamp state {Hanmoto.Publication.Revision.owner = Just fields.owner}
    RevisionPublished fields ->
      let AgentSession agent = fields.agentSession
          BlobDigests digests = fields.blobDigests
          entry = RevisionRecord fields.revisionId (fromIntegral fields.sequence) fields.contentDigest digests fields.actor agent fields.timestamp Nothing
       in touched fields.actor fields.timestamp $
            state
              { current = if fields.setCurrent then Just fields.revisionId else state.current,
                lastSequence = entry.sequence,
                revisions = Map.insert (revisionIdText fields.revisionId) entry state.revisions
              }
    CurrentRevisionChanged fields -> touched fields.actor fields.timestamp state {current = Just fields.revisionId}
    RevisionLabelled fields ->
      touched fields.actor fields.timestamp state {labels = Map.insert (labelIdText fields.labelId) fields.revisionId state.labels}
    RevisionWithdrawn fields ->
      let ReplacementRevision restore = fields.replacement
       in touched fields.actor fields.timestamp $
            state
              { current = if state.current == Just fields.revisionId then restore else state.current,
                revisions = Map.adjust (\revision -> revision {withdrawnAt = Just fields.timestamp}) (revisionIdText fields.revisionId) state.revisions
              }
    PublicationArchived fields -> touched fields.actor fields.timestamp state {status = Archived}
    PublicationRestored fields -> touched fields.actor fields.timestamp state {status = Active}
    PublicationAssociated fields -> touched fields.actor fields.timestamp state
    PublicationDissociated fields -> touched fields.actor fields.timestamp state
    PublicationErased fields -> PublicationState Erased Nothing Nothing 0 Map.empty Map.empty fields.actor fields.timestamp
  where
    touched actor timestamp state = state {lastActor = actor, lastChangedAt = timestamp}
