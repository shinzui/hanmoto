{-# LANGUAGE DeriveAnyClass #-}
{-# LANGUAGE UndecidableInstances #-}

module Hanmoto.Api.Publication
  ( ManagementRoutes (..),
    PublicationRoutes (..),
    Credentials,
    Retriable,
    Reply,
    CollectionRef (..),
    CollectionMembership (..),
    MembershipResult (..),
    PublicationDraft (..),
    ManifestDraft (..),
    ManifestEntry (..),
    PrepareResult (..),
    UploadTarget (..),
    UploadBytes (..),
    UploadResult (..),
    PublishRequest (..),
    PublishResult (..),
    AssociationRequest (..),
    AssociationView (..),
    AssociationResult (..),
    AssociationFailure (..),
    CurrentPrecondition (..),
    MoveCurrent (..),
    LabelRevision (..),
    WithdrawRequest (..),
    RoleRequest (..),
    AssignableRole (..),
    TransferOwnership (..),
    MutationResult (..),
    PublicationSummary (..),
    CurrentRevisionSummary (..),
    PublicationDetail (..),
    PublicationAnalytics (..),
    PublicationStatusFilter (..),
    PublicationRelationFilter (..),
    RevisionView (..),
    ViewGrant (..),
    ThumbnailBytes (..),
    ThumbnailResult (..),
    ThumbnailOutcome (..),
    DiscussionSource (..),
    DiscussionRevision (..),
    PassagePosition (..),
    PassageQuote (..),
    PassageSelector (..),
    PassageCapture (..),
    PassageSnapshot (..),
    ValidatedPassage (..),
    PassageResolution (..),
    PassageState (..),
    PassageVia (..),
    ShareDraft (..),
    ShareCreated (..),
    ShareRevoked (..),
    module Hanmoto.Api.Publication.Access,
    module Hanmoto.Api.Publication.Activity,
  )
where

import Data.Aeson (FromJSON (..), Options (..), ToJSON (..), camelTo2, defaultOptions, genericParseJSON, genericToEncoding, genericToJSON, withObject, (.!=), (.:), (.:?))
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as Lazy
import Data.Int (Int64)
import Data.OpenApi (NamedSchema (..), ToSchema (..), fromAesonOptions, genericDeclareNamedSchema)
import Data.OpenApi.ParamSchema (binarySchema)
import Data.SOP (I (..), NS (..))
import Data.Text (Text)
import Data.Time (UTCTime)
import Data.Word (Word64)
import GHC.Generics (Generic)
import Hanmoto.Api.Page (Paged)
import Hanmoto.Api.Publication.Access
import Hanmoto.Api.Publication.Activity
import Hanmoto.Api.Result (Outcome (..), Problem, ProblemJson, ProblemResponses, Responses)
import Network.HTTP.Media ((//))
import Relay.Pagination.Servant (RelayPage)
import Servant.API (Accept (..), Capture, Capture', Header, JSON, Lenient, MimeRender (..), MimeUnrender (..), NamedRoutes, NoFraming, OctetStream, Optional, QueryParam, QueryParam', QueryParams, ReqBody, ReqBody', Required, SourceIO, StdMethod (..), StreamBody, Strict, (:-), (:>))
import Servant.API.MultiVerb (AsUnion (..), MultiVerb, RespondAs, RespondEmpty, WithHeaders)
import Web.HttpApiData (FromHttpApiData (..), ToHttpApiData (..))

type Credentials api = Header "Authorization" Text :> Header "X-En-Biscuit" Text :> api

type Retriable api = Credentials (Header "Idempotency-Key" Text :> api)

type Reply method description result = MultiVerb method '[JSON, ProblemJson] (Responses description result) (Outcome result)

data WebP

instance Accept WebP where
  contentType _ = "image" // "webp"

newtype ThumbnailBytes = ThumbnailBytes ByteString
  deriving stock (Eq, Show)

instance ToSchema ThumbnailBytes where
  declareNamedSchema _ = pure (NamedSchema Nothing binarySchema)

instance MimeRender WebP ThumbnailBytes where
  mimeRender _ (ThumbnailBytes bytes) = Lazy.fromStrict bytes

instance MimeUnrender WebP ThumbnailBytes where
  mimeUnrender _ = Right . ThumbnailBytes . Lazy.toStrict

data ThumbnailResult
  = ThumbnailFound !ThumbnailBytes !Text
  | ThumbnailNotModified !Text
  deriving stock (Eq, Show)

newtype ThumbnailOutcome = ThumbnailOutcome (Outcome ThumbnailResult)
  deriving stock (Eq, Show)

type ThumbnailResponses =
  WithHeaders '[Header "ETag" Text] (ThumbnailBytes, Text) (RespondAs WebP 200 "Revision thumbnail" ThumbnailBytes)
    ': WithHeaders '[Header "ETag" Text] Text (RespondEmpty 304 "Thumbnail not modified")
    ': ProblemResponses

type ThumbnailReply = MultiVerb 'GET '[WebP, ProblemJson] ThumbnailResponses ThumbnailOutcome

instance AsUnion ThumbnailResponses ThumbnailOutcome where
  toUnion (ThumbnailOutcome outcome) =
    case toUnion @(Responses "" ThumbnailResult) outcome of
      Z (I (ThumbnailFound bytes etag)) -> Z (I (bytes, etag))
      Z (I (ThumbnailNotModified etag)) -> S (Z (I etag))
      S problem -> S (S problem)
  fromUnion =
    ThumbnailOutcome . \case
      Z (I (bytes, etag)) -> Success (ThumbnailFound bytes etag)
      S (Z (I etag)) -> Success (ThumbnailNotModified etag)
      S (S problem) -> fromUnion @(Responses "" ThumbnailResult) (S problem)

type DiscussionRef = QueryParam' '[Required, Strict] "canonicalRef" Text

data ManagementRoutes mode = ManagementRoutes
  { list ::
      mode
        :- Credentials
             ( RelayPage 20 100
                 :> QueryParam' '[Optional, Lenient] "status" PublicationStatusFilter
                 :> QueryParam' '[Optional, Lenient] "relation" PublicationRelationFilter
                 :> QueryParam' '[Optional, Lenient] "q" Text
                 :> QueryParam' '[Optional, Lenient] "collection" Text
                 :> Paged 'GET "Visible publications" PublicationSummary
             ),
    publication :: mode :- Capture "publication" Text :> NamedRoutes PublicationRoutes
  }
  deriving stock (Generic)

data PublicationRoutes mode = PublicationRoutes
  { create :: mode :- Retriable (ReqBody '[JSON] PublicationDraft :> Reply 'PUT "Publication created" MutationResult),
    detail :: mode :- Credentials (Reply 'GET "Publication details" PublicationDetail),
    analytics :: mode :- "analytics" :> Retriable (ReqBody '[JSON] PublicationAnalytics :> Reply 'PUT "Publication analytics preference recorded" PublicationAnalytics),
    retitle :: mode :- Retriable (ReqBody '[JSON] PublicationDraft :> Reply 'PATCH "Publication retitled" MutationResult),
    prepare :: mode :- "uploads" :> Retriable (ReqBody '[JSON] ManifestDraft :> Reply 'POST "Upload prepared" PrepareResult),
    upload :: mode :- "uploads" :> Capture "upload" Text :> Capture "digest" Text :> Retriable (StreamBody NoFraming OctetStream (SourceIO UploadBytes) :> Reply 'PUT "File staged" UploadResult),
    publish :: mode :- "publish" :> Retriable (ReqBody '[JSON] PublishRequest :> Reply 'POST "Revision published" PublishResult),
    current :: mode :- "current" :> Credentials (Reply 'GET "Current revision" RevisionView),
    setCurrent :: mode :- "current" :> Retriable (ReqBody '[JSON] MoveCurrent :> Reply 'PUT "Current revision set" MutationResult),
    history :: mode :- "revisions" :> Credentials (RelayPage 20 100 :> QueryParam' '[Optional, Lenient] "includeWithdrawn" Bool :> Paged 'GET "Revision history" RevisionView),
    revision :: mode :- "revisions" :> Capture "revision" Text :> Credentials (Reply 'GET "Requested revision" RevisionView),
    thumbnail :: mode :- "revisions" :> Capture "revision" Text :> "thumbnail" :> Credentials (Header "If-None-Match" Text :> ThumbnailReply),
    viewGrant :: mode :- "revisions" :> Capture "revision" Text :> "view-grant" :> Credentials (Reply 'POST "Revision view grant" ViewGrant),
    discussionSource :: mode :- "discussion-source" :> Credentials (DiscussionRef :> QueryParam "revisionNumber" Int64 :> QueryParam "manifestDigest" Text :> Reply 'GET "Authorized discussion source" DiscussionSource),
    validatePassage :: mode :- "discussion-source" :> "validate-passage" :> Credentials (DiscussionRef :> ReqBody' '[Required, Lenient] '[JSON] PassageCapture :> Reply 'POST "Passage verified on the captured revision" ValidatedPassage),
    resolvePassage :: mode :- "discussion-source" :> "resolve-passage" :> Credentials (DiscussionRef :> ReqBody' '[Required, Lenient] '[JSON] ValidatedPassage :> Reply 'POST "Saved passage located on the current revision" PassageResolution),
    listRoles :: mode :- "roles" :> Capture' '[Lenient] "role" RoleName :> Credentials (RelayPage 20 100 :> Paged 'GET "Holders of a role" RoleAssignment),
    listShares :: mode :- "shares" :> Credentials (RelayPage 20 100 :> QueryParam' '[Optional, Lenient] "status" ShareStatusFilter :> Paged 'GET "Share links" ShareView),
    activity :: mode :- "activity" :> Credentials (RelayPage 20 100 :> QueryParams "kind" ActivityKindParam :> Paged 'GET "Publication activity, newest first" ActivityEntry),
    listLabels :: mode :- "labels" :> Credentials (RelayPage 20 100 :> Paged 'GET "Revision labels" LabelView),
    createShare :: mode :- "shares" :> Retriable (ReqBody '[JSON] ShareDraft :> Reply 'POST "Share created" ShareCreated),
    revokeShare :: mode :- "shares" :> Capture "share" Text :> Credentials (Reply 'DELETE "Share revoked" ShareRevoked),
    labelled :: mode :- "labels" :> Capture "label" Text :> Credentials (Reply 'GET "Labelled revision" RevisionView),
    setLabel :: mode :- "labels" :> Capture "label" Text :> Retriable (ReqBody '[JSON] LabelRevision :> Reply 'PUT "Revision labelled" MutationResult),
    withdraw :: mode :- "revisions" :> Capture "revision" Text :> "withdraw" :> Retriable (ReqBody '[JSON] WithdrawRequest :> Reply 'POST "Revision withdrawn" MutationResult),
    setRole :: mode :- "roles" :> Retriable (ReqBody '[JSON] RoleRequest :> Reply 'PUT "Publication role set" MutationResult),
    transfer :: mode :- "owner" :> Retriable (ReqBody '[JSON] TransferOwnership :> Reply 'PUT "Publication owner transferred" MutationResult),
    archive :: mode :- "archive" :> Retriable (Reply 'POST "Publication archived" MutationResult),
    restore :: mode :- "restore" :> Retriable (Reply 'POST "Publication restored" MutationResult),
    erase :: mode :- Retriable (Reply 'DELETE "Publication erased" MutationResult),
    placeInCollection :: mode :- "collection" :> Retriable (ReqBody '[JSON] CollectionMembership :> Reply 'PUT "Publication placed in a collection" MembershipResult),
    leaveCollection :: mode :- "collection" :> Retriable (Reply 'DELETE "Publication removed from its collection" MembershipResult),
    inheritedRoles :: mode :- "collection" :> "roles" :> Capture' '[Lenient] "role" RoleName :> Credentials (RelayPage 20 100 :> Paged 'GET "Holders of a role inherited from the collection" RoleAssignment),
    associate :: mode :- "association" :> Retriable (ReqBody '[JSON] AssociationRequest :> Reply 'PUT "Publication associated with a Mori project" AssociationResult),
    dissociate :: mode :- "association" :> Retriable (Reply 'DELETE "Publication dissociated from its Mori project" AssociationResult)
  }
  deriving stock (Generic)

data DiscussionSource = DiscussionSource
  { canonicalRef :: !Text,
    title :: !Text,
    revision :: !DiscussionRevision,
    revisionId :: !Text,
    isCurrent :: !Bool,
    contentFormat :: !Text,
    canonicalTextVersion :: !Text,
    canonicalText :: !Text,
    selectorCapabilities :: ![Text],
    deepLink :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data DiscussionRevision = DiscussionRevision
  { number :: !Int64,
    token :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PassagePosition = PassagePosition
  { start :: !Int,
    end :: !Int
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PassageQuote = PassageQuote
  { exact :: !Text,
    prefix :: !(Maybe Text),
    suffix :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToSchema)

instance ToJSON PassageQuote where
  toJSON = genericToJSON omitAbsent
  toEncoding = genericToEncoding omitAbsent

data PassageSelector = PassageSelector
  { canonicalTextVersion :: !Text,
    position :: !PassagePosition,
    quote :: !PassageQuote,
    blockId :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToSchema)

instance ToJSON PassageSelector where
  toJSON = genericToJSON omitAbsent
  toEncoding = genericToEncoding omitAbsent

data PassageCapture = PassageCapture
  { revision :: !DiscussionRevision,
    selector :: !PassageSelector
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PassageSnapshot = PassageSnapshot
  { title :: !Text,
    quote :: !Text,
    prefix :: !Text,
    suffix :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ValidatedPassage = ValidatedPassage
  { canonicalRef :: !Text,
    revision :: !DiscussionRevision,
    selector :: !PassageSelector,
    snapshot :: !PassageSnapshot
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PassageResolution = PassageResolution
  { original :: !ValidatedPassage,
    checkedRevision :: !DiscussionRevision,
    state :: !PassageState,
    position :: !(Maybe PassagePosition),
    candidates :: !(Maybe [PassagePosition]),
    via :: !PassageVia
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToSchema)

instance ToJSON PassageResolution where
  toJSON = genericToJSON omitAbsent
  toEncoding = genericToEncoding omitAbsent

omitAbsent :: Options
omitAbsent = defaultOptions {omitNothingFields = True}

data PassageState = Unchanged | Relocated | Ambiguous | Orphaned
  deriving stock (Eq, Show, Generic)

data PassageVia = Revision | Quote | QuoteContext
  deriving stock (Eq, Show, Generic)

resolutionOptions :: Options
resolutionOptions = defaultOptions {constructorTagModifier = camelTo2 '_'}

instance FromJSON PassageState where
  parseJSON = genericParseJSON resolutionOptions

instance ToJSON PassageState where
  toJSON = genericToJSON resolutionOptions

instance ToSchema PassageState where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions resolutionOptions)

instance FromJSON PassageVia where
  parseJSON = genericParseJSON resolutionOptions

instance ToJSON PassageVia where
  toJSON = genericToJSON resolutionOptions

instance ToSchema PassageVia where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions resolutionOptions)

data CollectionRef = CollectionRef {collection :: !Text, title :: !(Maybe Text)}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON, ToSchema)

data CollectionMembership = CollectionMembership {collection :: !Text}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON, ToSchema)

data MembershipResult = MembershipResult {publication :: !Text, collection :: !(Maybe Text), changed :: !Bool}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON, ToSchema)

data PublicationDraft = PublicationDraft
  { title :: !Text,
    description :: !(Maybe Text),
    collection :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ManifestEntry = ManifestEntry
  { path :: !Text,
    sha256 :: !Text,
    size :: !Word64,
    mediaType :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ManifestDraft = ManifestDraft
  { entryPath :: !(Maybe Text),
    files :: ![ManifestEntry]
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data UploadTarget = UploadTarget
  { digest :: !Text,
    url :: !Text,
    headers :: ![(Text, Text)]
  }
  deriving stock (Eq, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PrepareResult = PrepareResult
  { uploadId :: !Text,
    revisionId :: !Text,
    missing :: ![Text],
    directUploads :: ![UploadTarget]
  }
  deriving stock (Eq, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

newtype UploadBytes = UploadBytes ByteString

instance MimeRender OctetStream UploadBytes where
  mimeRender _ (UploadBytes bytes) = Lazy.fromStrict bytes

instance MimeUnrender OctetStream UploadBytes where
  mimeUnrender _ = Right . UploadBytes . Lazy.toStrict

instance ToSchema UploadBytes where
  declareNamedSchema _ = pure (NamedSchema Nothing binarySchema)

newtype UploadResult = UploadResult {staged :: Bool}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

-- | Omit the precondition for any current revision. A supplied precondition
-- with a null revision requires that the publication have no current revision.
newtype CurrentPrecondition = CurrentPrecondition {revision :: Maybe Text}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PublishRequest = PublishRequest
  { uploadId :: !Text,
    message :: !(Maybe Text),
    expectedCurrent :: !(Maybe CurrentPrecondition),
    setCurrent :: !Bool,
    -- | Associate after a successful publish. A failed association leaves the
    -- revision published and is reported in the result.
    association :: !(Maybe AssociationRequest)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

-- | Any Mori project reference, such as an alias; Hanmoto stores the canonical one.
data AssociationRequest = AssociationRequest
  { project :: !Text,
    slug :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data AssociationView = AssociationView
  { project :: !Text,
    slug :: !Text,
    -- | The unpinned publication URI. It identifies the publication and grants no access.
    moriUri :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data AssociationResult = AssociationResult
  { publication :: !Text,
    association :: !(Maybe AssociationView),
    changed :: !Bool
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

-- | The publish succeeded and the association did not. Retry with PUT
-- association and this operation key, or repeat the publish with its own key.
data AssociationFailure = AssociationFailure
  { problem :: !Problem,
    operationKey :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PublishResult = PublishResult
  { publication :: !Text,
    revision :: !Text,
    sequence :: !Int64,
    digest :: !Text,
    viewerUrl :: !Text,
    current :: !(Maybe Text),
    changed :: !Bool,
    -- | The URI pinned to this revision, present only for an associated publication.
    moriUri :: !(Maybe Text),
    externalFollowCount :: !Int64,
    association :: !(Maybe AssociationView),
    associationFailure :: !(Maybe AssociationFailure)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, ToSchema)

instance FromJSON PublishResult where
  parseJSON = withObject "PublishResult" $ \value ->
    PublishResult
      <$> value .: "publication"
      <*> value .: "revision"
      <*> value .: "sequence"
      <*> value .: "digest"
      <*> value .: "viewerUrl"
      <*> value .:? "current"
      <*> value .: "changed"
      <*> value .:? "moriUri"
      <*> value .:? "externalFollowCount" .!= 0
      <*> value .:? "association"
      <*> value .:? "associationFailure"

data MoveCurrent = MoveCurrent
  { revision :: !Text,
    expectedCurrent :: !(Maybe CurrentPrecondition)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

newtype LabelRevision = LabelRevision {revision :: Text}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data WithdrawRequest = WithdrawRequest
  { reason :: !Text,
    replacement :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data AssignableRole = Manager | Editor | Commenter | Viewer
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data RoleRequest = RoleRequest
  { principal :: !Text,
    role :: !AssignableRole,
    present :: !Bool
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

newtype TransferOwnership = TransferOwnership {owner :: Text}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data MutationResult = MutationResult
  { publication :: !Text,
    revision :: !(Maybe Text),
    current :: !(Maybe Text),
    changed :: !Bool,
    cleanupPending :: !Bool
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data CurrentRevisionSummary = CurrentRevisionSummary
  { revision :: !Text,
    sequence :: !Int64,
    viewerUrl :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PublicationSummary = PublicationSummary
  { publication :: !Text,
    title :: !Text,
    description :: !(Maybe Text),
    status :: !Text,
    owner :: !(Maybe Text),
    createdAt :: !UTCTime,
    updatedAt :: !UTCTime,
    current :: !(Maybe CurrentRevisionSummary),
    revisionCount :: !Int64,
    association :: !(Maybe AssociationView),
    collection :: !(Maybe CollectionRef)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PublicationDetail = PublicationDetail
  { summary :: !PublicationSummary,
    -- | Clients ignore capability names they do not recognize.
    capabilities :: ![Text],
    analyticsEnabled :: !Bool
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

newtype PublicationAnalytics = PublicationAnalytics
  { analyticsEnabled :: Bool
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data PublicationStatusFilter = StatusActive | StatusArchived
  deriving stock (Eq, Show, Bounded, Enum)

instance ToHttpApiData PublicationStatusFilter where
  toUrlPiece StatusActive = "active"
  toUrlPiece StatusArchived = "archived"

instance FromHttpApiData PublicationStatusFilter where
  parseUrlPiece "active" = Right StatusActive
  parseUrlPiece "archived" = Right StatusArchived
  parseUrlPiece _ = Left "Expected active or archived"

data PublicationRelationFilter = AnyRelation | Owned | Managed | Editable | Granted
  deriving stock (Eq, Show, Bounded, Enum)

instance ToHttpApiData PublicationRelationFilter where
  toUrlPiece = \case
    AnyRelation -> "any"
    Owned -> "owned"
    Managed -> "managed"
    Editable -> "editable"
    Granted -> "granted"

instance FromHttpApiData PublicationRelationFilter where
  parseUrlPiece = \case
    "any" -> Right AnyRelation
    "owned" -> Right Owned
    "managed" -> Right Managed
    "editable" -> Right Editable
    "granted" -> Right Granted
    _ -> Left "Expected any, owned, managed, editable or granted"

data RevisionView = RevisionView
  { revision :: !Text,
    sequence :: !Int64,
    digest :: !Text,
    author :: !Text,
    agentSession :: !(Maybe Text),
    publishedAt :: !UTCTime,
    withdrawnAt :: !(Maybe UTCTime),
    message :: !(Maybe Text),
    viewerUrl :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ViewGrant = ViewGrant
  { url :: !Text,
    expiresAt :: !UTCTime
  }
  deriving stock (Eq, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ShareDraft = ShareDraft
  { audience :: !ShareAudience,
    revision :: !(Maybe Text),
    followCurrent :: !Bool,
    note :: !(Maybe Text),
    expiresInSeconds :: !(Maybe Int)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, ToSchema)

instance FromJSON ShareDraft where
  parseJSON = withObject "ShareDraft" $ \value ->
    ShareDraft
      <$> value .: "audience"
      <*> value .:? "revision"
      <*> value .:? "followCurrent" .!= False
      <*> value .:? "note"
      <*> value .:? "expiresInSeconds"

data ShareCreated = ShareCreated
  { share :: !Text,
    url :: !(Maybe Text),
    expiresAt :: !UTCTime
  }
  deriving stock (Eq, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ShareRevoked = ShareRevoked
  { share :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)
