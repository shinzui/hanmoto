{-# LANGUAGE DeriveAnyClass #-}
{-# LANGUAGE UndecidableInstances #-}

module Hanmoto.Api.Result
  ( Outcome (..),
    Responses,
    ProblemResponses,
    Problem (..),
    ProblemJson,
    problemJsonOptions,
    ProblemSpec (..),
    problemCatalog,
    middlewareOnly,
    problem,
    problemOutcome,
    operationKey,
    idempotencyKey,
    shareId,
    revisionNumber,
    selectorUnsupported,
    selectorMalformed,
    shareExpiry,
    shareNote,
    shareScope,
    title,
    owner,
    member,
    pageLimit,
    uploadId,
    revisionId,
    collectionId,
    collectionUnavailable,
    collectionConflict,
    collectionExists,
    publicationId,
    entryPath,
    path,
    digest,
    fileSize,
    mediaType,
    manifest,
    uploadMissing,
    fileNotDeclared,
    entryText,
    metadata,
    project,
    slug,
    projectUnknown,
    slugTaken,
    associationChanged,
    bodyParseError,
    badRequest,
    invalidCredentials,
    permissionDenied,
    ownerRequired,
    corsOriginDenied,
    publicationUnavailable,
    referenceUnresolved,
    revisionUnavailable,
    thumbnailUnavailable,
    notFound,
    methodNotAllowed,
    notAcceptable,
    revisionWithdrawn,
    revisionDigestMismatch,
    selectorRevisionMismatch,
    operationKeyConflict,
    publicationExists,
    publicationConflict,
    generationChanged,
    uploadExpired,
    currentConflict,
    maxFiles,
    maxFileBytes,
    maxTotalBytes,
    maxManifestBytes,
    unsupportedMediaType,
    internalError,
    authorizationUnavailable,
    referenceUnavailable,
    viewSigningUnavailable,
    sharingUnavailable,
    databaseUnavailable,
    uploadSigningUnavailable,
    storageUnavailable,
  )
where

import Data.Aeson (FromJSON (..), Options (..), ToJSON (..), defaultOptions, eitherDecode, encode, genericParseJSON, genericToJSON)
import Data.OpenApi (ToSchema (..), genericDeclareNamedSchema)
import Data.OpenApi qualified as Schema
import Data.SOP (I (..), NS (..))
import Data.Text (Text)
import GHC.Generics (Generic)
import GHC.TypeLits (Symbol)
import Network.HTTP.Media ((//))
import Servant.API (Accept (..), JSON, MimeRender (..), MimeUnrender (..))
import Servant.API.MultiVerb (AsUnion (..), RespondAs)

data Problem = Problem
  { problemType :: !Text,
    title :: !Text,
    status :: !Int,
    detail :: !Text,
    code :: !Text,
    retryable :: !Bool,
    actualCurrent :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)

problemField :: String -> String
problemField "problemType" = "type"
problemField name = name

problemJsonOptions :: Options
problemJsonOptions = defaultOptions {fieldLabelModifier = problemField}

instance ToJSON Problem where
  toJSON = genericToJSON problemJsonOptions

instance FromJSON Problem where
  parseJSON = genericParseJSON problemJsonOptions

instance ToSchema Problem where
  declareNamedSchema = genericDeclareNamedSchema (Schema.fromAesonOptions problemJsonOptions)

data ProblemJson

instance Accept ProblemJson where
  contentType _ = "application" // "problem+json"

instance MimeRender ProblemJson Problem where
  mimeRender _ = encode

instance MimeUnrender ProblemJson Problem where
  mimeUnrender _ = eitherDecode

data Outcome a
  = Success a
  | BadRequest !Problem
  | Unauthenticated !Problem
  | Forbidden !Problem
  | NotFound !Problem
  | Conflict !Problem
  | LimitExceeded !Problem
  | InternalFault !Problem
  | Unavailable !Problem
  deriving stock (Eq, Show)

type Responses (description :: Symbol) a =
  RespondAs JSON 200 description a ': ProblemResponses

type ProblemResponses =
  '[ RespondAs ProblemJson 400 "Invalid request" Problem,
     RespondAs ProblemJson 401 "Authentication required" Problem,
     RespondAs ProblemJson 403 "Permission required" Problem,
     RespondAs ProblemJson 404 "Publication or revision unavailable" Problem,
     RespondAs ProblemJson 409 "Conflict" Problem,
     RespondAs ProblemJson 413 "Publication limit exceeded" Problem,
     RespondAs ProblemJson 500 "Internal fault" Problem,
     RespondAs ProblemJson 503 "Dependency unavailable" Problem
   ]

instance AsUnion (Responses description a) (Outcome a) where
  toUnion = \case
    Success value -> Z (I value)
    BadRequest value -> S (Z (I value))
    Unauthenticated value -> S (S (Z (I value)))
    Forbidden value -> S (S (S (Z (I value))))
    NotFound value -> S (S (S (S (Z (I value)))))
    Conflict value -> S (S (S (S (S (Z (I value))))))
    LimitExceeded value -> S (S (S (S (S (S (Z (I value)))))))
    InternalFault value -> S (S (S (S (S (S (S (Z (I value))))))))
    Unavailable value -> S (S (S (S (S (S (S (S (Z (I value)))))))))
  fromUnion = \case
    Z (I value) -> Success value
    S (Z (I value)) -> BadRequest value
    S (S (Z (I value))) -> Unauthenticated value
    S (S (S (Z (I value)))) -> Forbidden value
    S (S (S (S (Z (I value))))) -> NotFound value
    S (S (S (S (S (Z (I value)))))) -> Conflict value
    S (S (S (S (S (S (Z (I value))))))) -> LimitExceeded value
    S (S (S (S (S (S (S (Z (I value)))))))) -> InternalFault value
    S (S (S (S (S (S (S (S (Z (I value))))))))) -> Unavailable value
    S (S (S (S (S (S (S (S (S (impossible))))))))) -> case impossible of {}

-- Codes, titles and statuses form part of the public contract.
data ProblemSpec = ProblemSpec
  { code :: !Text,
    status :: !Int,
    title :: !Text,
    retryable :: !Bool
  }
  deriving stock (Eq, Show)

problem :: ProblemSpec -> Text -> Problem
problem spec detail = Problem "about:blank" spec.title spec.status detail spec.code spec.retryable Nothing

problemOutcome :: ProblemSpec -> Text -> Outcome a
problemOutcome spec detail =
  let value = problem spec detail
   in case spec.status of
        400 -> BadRequest value
        401 -> Unauthenticated value
        403 -> Forbidden value
        404 -> NotFound value
        409 -> Conflict value
        413 -> LimitExceeded value
        500 -> InternalFault value
        503 -> Unavailable value
        _ -> error "The problem status is reserved for the HTTP boundary"

middlewareOnly :: [ProblemSpec]
middlewareOnly = [methodNotAllowed, notAcceptable, unsupportedMediaType]

problemCatalog :: [ProblemSpec]
problemCatalog =
  [ operationKey,
    idempotencyKey,
    shareId,
    revisionNumber,
    selectorUnsupported,
    selectorMalformed,
    shareExpiry,
    shareNote,
    shareScope,
    title,
    owner,
    member,
    pageLimit,
    uploadId,
    revisionId,
    collectionId,
    collectionUnavailable,
    collectionConflict,
    collectionExists,
    publicationId,
    entryPath,
    path,
    digest,
    fileSize,
    mediaType,
    manifest,
    uploadMissing,
    fileNotDeclared,
    entryText,
    metadata,
    project,
    slug,
    projectUnknown,
    bodyParseError,
    badRequest,
    invalidCredentials,
    permissionDenied,
    ownerRequired,
    corsOriginDenied,
    publicationUnavailable,
    referenceUnresolved,
    revisionUnavailable,
    thumbnailUnavailable,
    notFound,
    slugTaken,
    associationChanged,
    revisionWithdrawn,
    revisionDigestMismatch,
    selectorRevisionMismatch,
    operationKeyConflict,
    publicationExists,
    publicationConflict,
    generationChanged,
    uploadExpired,
    currentConflict,
    maxFiles,
    maxFileBytes,
    maxTotalBytes,
    maxManifestBytes,
    internalError,
    authorizationUnavailable,
    referenceUnavailable,
    viewSigningUnavailable,
    sharingUnavailable,
    databaseUnavailable,
    uploadSigningUnavailable,
    storageUnavailable
  ]
    <> middlewareOnly

operationKey, idempotencyKey, shareId, revisionNumber, selectorUnsupported, selectorMalformed, shareExpiry, shareNote, shareScope, title, owner, member, pageLimit, uploadId, revisionId, publicationId, entryPath, path, digest, fileSize, mediaType, manifest, uploadMissing, fileNotDeclared, entryText, metadata :: ProblemSpec
operationKey = ProblemSpec "operation_key" 400 "Invalid request" False
idempotencyKey = ProblemSpec "idempotency_key" 400 "Invalid request" False
shareId = ProblemSpec "share_id" 400 "Invalid request" False
revisionNumber = ProblemSpec "revision_number" 400 "Invalid request" False
selectorUnsupported = ProblemSpec "selector_unsupported" 400 "Invalid request" False
selectorMalformed = ProblemSpec "selector_malformed" 400 "Invalid request" False
shareExpiry = ProblemSpec "share_expiry" 400 "Invalid request" False
shareNote = ProblemSpec "share_note" 400 "Invalid request" False
shareScope = ProblemSpec "share_scope" 400 "Invalid request" False
title = ProblemSpec "title" 400 "Invalid request" False
owner = ProblemSpec "owner" 400 "Invalid request" False
member = ProblemSpec "member" 400 "Invalid request" False
pageLimit = ProblemSpec "page_limit" 400 "Invalid request" False
uploadId = ProblemSpec "upload_id" 400 "Invalid request" False
revisionId = ProblemSpec "revision_id" 400 "Invalid request" False
publicationId = ProblemSpec "publication_id" 400 "Invalid request" False
entryPath = ProblemSpec "entry_path" 400 "Invalid request" False
path = ProblemSpec "path" 400 "Invalid request" False
digest = ProblemSpec "digest" 400 "Invalid request" False
fileSize = ProblemSpec "file_size" 400 "Invalid request" False
mediaType = ProblemSpec "media_type" 400 "Invalid request" False
manifest = ProblemSpec "manifest" 400 "Invalid request" False
uploadMissing = ProblemSpec "upload_missing" 400 "Invalid request" False
fileNotDeclared = ProblemSpec "file_not_declared" 400 "Invalid request" False
entryText = ProblemSpec "entry_text" 400 "Invalid request" False
metadata = ProblemSpec "metadata" 400 "Invalid request" False

-- | A project must be a Mori project URI, and a slug lowercase words joined by hyphens.
project, slug, projectUnknown :: ProblemSpec
project = ProblemSpec "project" 400 "Invalid request" False
slug = ProblemSpec "slug" 400 "Invalid request" False
projectUnknown = ProblemSpec "project_unknown" 400 "Invalid request" False

slugTaken, associationChanged :: ProblemSpec
slugTaken = ProblemSpec "slug_taken" 409 "Conflict" False
associationChanged = ProblemSpec "association_changed" 409 "Conflict" False

bodyParseError, badRequest :: ProblemSpec
bodyParseError = ProblemSpec "body_parse_error" 400 "Bad request" False
badRequest = ProblemSpec "bad_request" 400 "Bad request" False

invalidCredentials :: ProblemSpec
invalidCredentials = ProblemSpec "invalid_credentials" 401 "Authentication required" False

permissionDenied :: ProblemSpec
permissionDenied = ProblemSpec "permission_denied" 403 "Permission required" False

ownerRequired :: ProblemSpec
ownerRequired = ProblemSpec "owner_required" 403 "Accountable owner required" False

corsOriginDenied :: ProblemSpec
corsOriginDenied = ProblemSpec "cors_origin_denied" 403 "Origin not allowed" False

publicationUnavailable :: ProblemSpec
publicationUnavailable = ProblemSpec "publication_unavailable" 404 "Publication or revision unavailable" False

referenceUnresolved, revisionUnavailable :: ProblemSpec
referenceUnresolved = ProblemSpec "reference_unresolved" 404 "Discussion source unavailable" False
revisionUnavailable = ProblemSpec "revision_unavailable" 404 "Discussion source unavailable" False

notFound :: ProblemSpec
notFound = ProblemSpec "not_found" 404 "Not found" False

methodNotAllowed :: ProblemSpec
methodNotAllowed = ProblemSpec "method_not_allowed" 405 "Method not allowed" False

notAcceptable :: ProblemSpec
notAcceptable = ProblemSpec "not_acceptable" 406 "Not acceptable" False

revisionWithdrawn, revisionDigestMismatch, selectorRevisionMismatch, operationKeyConflict, publicationExists, publicationConflict, generationChanged, uploadExpired :: ProblemSpec
revisionWithdrawn = ProblemSpec "revision_withdrawn" 409 "Conflict" False
revisionDigestMismatch = ProblemSpec "revision_digest_mismatch" 409 "Conflict" False
selectorRevisionMismatch = ProblemSpec "selector_revision_mismatch" 409 "Conflict" False
operationKeyConflict = ProblemSpec "operation_key_conflict" 409 "Conflict" False
publicationExists = ProblemSpec "publication_exists" 409 "Conflict" False
publicationConflict = ProblemSpec "publication_conflict" 409 "Conflict" False
generationChanged = ProblemSpec "generation_changed" 409 "Conflict" False
uploadExpired = ProblemSpec "upload_expired" 409 "Conflict" False

currentConflict :: ProblemSpec
currentConflict = ProblemSpec "current_conflict" 409 "Current revision changed" False

maxFiles, maxFileBytes, maxTotalBytes, maxManifestBytes :: ProblemSpec
maxFiles = ProblemSpec "max_files" 413 "Publication limit exceeded" False
maxFileBytes = ProblemSpec "max_file_bytes" 413 "Publication limit exceeded" False
maxTotalBytes = ProblemSpec "max_total_bytes" 413 "Publication limit exceeded" False
maxManifestBytes = ProblemSpec "max_manifest_bytes" 413 "Publication limit exceeded" False

unsupportedMediaType :: ProblemSpec
unsupportedMediaType = ProblemSpec "unsupported_media_type" 415 "Unsupported media type" False

internalError :: ProblemSpec
internalError = ProblemSpec "internal_error" 500 "Internal fault" False

authorizationUnavailable, referenceUnavailable, viewSigningUnavailable, sharingUnavailable, databaseUnavailable, uploadSigningUnavailable, storageUnavailable :: ProblemSpec
authorizationUnavailable = ProblemSpec "authorization_unavailable" 503 "Dependency unavailable" True
referenceUnavailable = ProblemSpec "reference_unavailable" 503 "Dependency unavailable" True
viewSigningUnavailable = ProblemSpec "view_signing_unavailable" 503 "Dependency unavailable" True
sharingUnavailable = ProblemSpec "sharing_unavailable" 503 "Dependency unavailable" True
databaseUnavailable = ProblemSpec "database_unavailable" 503 "Dependency unavailable" True
uploadSigningUnavailable = ProblemSpec "upload_signing_unavailable" 503 "Dependency unavailable" True
storageUnavailable = ProblemSpec "storage_unavailable" 503 "Dependency unavailable" True

thumbnailUnavailable :: ProblemSpec
thumbnailUnavailable = ProblemSpec "thumbnail_unavailable" 404 "Thumbnail unavailable" False

collectionId, collectionUnavailable, collectionConflict, collectionExists :: ProblemSpec
collectionId = ProblemSpec "collection_id" 400 "Invalid request" False
collectionUnavailable = ProblemSpec "collection_unavailable" 404 "Collection unavailable" False
collectionConflict = ProblemSpec "collection_conflict" 409 "Conflict" False
collectionExists = ProblemSpec "collection_exists" 409 "Conflict" False
