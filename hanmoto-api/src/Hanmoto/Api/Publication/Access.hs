{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Api.Publication.Access
  ( RoleName (..),
    SubjectKind (..),
    RoleAssignment (..),
    ShareAudience (..),
    ShareStatus (..),
    ShareStatusFilter (..),
    ShareView (..),
    PublicationShareView (..),
    LabelView (..),
  )
where

import Control.Lens ((&), (?~))
import Data.Aeson (FromJSON (..), Options (..), ToJSON (..), defaultOptions, genericParseJSON, genericToJSON, withText)
import Data.Char (toLower)
import Data.Int (Int64)
import Data.OpenApi (OpenApiType (..), OpenApiTypeValue (..), ToParamSchema (..), ToSchema (..), enum_, fromAesonOptions, genericDeclareNamedSchema, type_)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Web.HttpApiData (FromHttpApiData (..), ToHttpApiData (..))

data RoleName = OwnerRole | ManagerRole | EditorRole | CommenterRole | ViewerRole
  deriving stock (Eq, Show, Enum, Bounded, Generic)

instance ToHttpApiData RoleName where
  toUrlPiece = \case
    OwnerRole -> "owner"
    ManagerRole -> "manager"
    EditorRole -> "editor"
    CommenterRole -> "commenter"
    ViewerRole -> "viewer"

instance FromHttpApiData RoleName where
  parseUrlPiece = \case
    "owner" -> Right OwnerRole
    "manager" -> Right ManagerRole
    "editor" -> Right EditorRole
    "commenter" -> Right CommenterRole
    "viewer" -> Right ViewerRole
    _ -> Left "Expected owner, manager, editor, commenter or viewer"

instance ToJSON RoleName where
  toJSON = toJSON . toUrlPiece

instance FromJSON RoleName where
  parseJSON = withText "RoleName" (either (fail . Text.unpack) pure . parseUrlPiece)

instance ToSchema RoleName where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions kindOptions)

instance ToParamSchema RoleName where
  toParamSchema _ =
    mempty
      & type_ ?~ OpenApiTypeSingle OpenApiString
      & enum_ ?~ map toJSON ([minBound .. maxBound] :: [RoleName])

data SubjectKind = PersonKind | AgentKind | TeamKind
  deriving stock (Eq, Show, Generic)

kindOptions :: Options
kindOptions = defaultOptions {constructorTagModifier = map toLower . reverse . drop 4 . reverse}

instance ToJSON SubjectKind where
  toJSON = genericToJSON kindOptions

instance FromJSON SubjectKind where
  parseJSON = genericParseJSON kindOptions

instance ToSchema SubjectKind where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions kindOptions)

data RoleAssignment = RoleAssignment
  { subject :: !Text,
    subjectKind :: !SubjectKind,
    role :: !RoleName
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ShareAudience = Internal | External
  deriving stock (Bounded, Enum, Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

instance ToHttpApiData ShareAudience where
  toUrlPiece Internal = "Internal"
  toUrlPiece External = "External"

instance FromHttpApiData ShareAudience where
  parseUrlPiece "Internal" = Right Internal
  parseUrlPiece "External" = Right External
  parseUrlPiece _ = Left "Expected Internal or External"

instance ToParamSchema ShareAudience where
  toParamSchema _ =
    mempty
      & type_ ?~ OpenApiTypeSingle OpenApiString
      & enum_ ?~ map toJSON ([minBound .. maxBound] :: [ShareAudience])

data ShareStatus = ShareLinkActive | ShareLinkRevoked | ShareLinkExpired
  deriving stock (Eq, Show, Enum, Bounded, Generic)

instance ToHttpApiData ShareStatus where
  toUrlPiece = \case
    ShareLinkActive -> "active"
    ShareLinkRevoked -> "revoked"
    ShareLinkExpired -> "expired"

instance FromHttpApiData ShareStatus where
  parseUrlPiece = \case
    "active" -> Right ShareLinkActive
    "revoked" -> Right ShareLinkRevoked
    "expired" -> Right ShareLinkExpired
    _ -> Left "Expected active, revoked or expired"

instance ToJSON ShareStatus where
  toJSON = toJSON . toUrlPiece

instance FromJSON ShareStatus where
  parseJSON = withText "ShareStatus" (either (fail . Text.unpack) pure . parseUrlPiece)

instance ToSchema ShareStatus where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions defaultOptions {constructorTagModifier = map toLower . drop 9})

data ShareStatusFilter = AnyShareStatus | FilterShareStatus !ShareStatus
  deriving stock (Eq, Show)

instance ToHttpApiData ShareStatusFilter where
  toUrlPiece AnyShareStatus = "any"
  toUrlPiece (FilterShareStatus status) = toUrlPiece status

instance FromHttpApiData ShareStatusFilter where
  parseUrlPiece "any" = Right AnyShareStatus
  parseUrlPiece name = FilterShareStatus <$> parseUrlPiece name

instance ToParamSchema ShareStatusFilter where
  toParamSchema _ =
    mempty
      & type_ ?~ OpenApiTypeSingle OpenApiString
      & enum_ ?~ ("any" : map toJSON ([minBound .. maxBound] :: [ShareStatus]))

data ShareView = ShareView
  { share :: !Text,
    audience :: !ShareAudience,
    revision :: !(Maybe Text),
    followCurrent :: !Bool,
    note :: !(Maybe Text),
    creator :: !Text,
    createdAt :: !UTCTime,
    expiresAt :: !UTCTime,
    status :: !ShareStatus,
    revokedAt :: !(Maybe UTCTime)
  }
  deriving stock (Eq, Show, Generic)

shareOptions :: Options
shareOptions = defaultOptions {omitNothingFields = True}

instance ToJSON ShareView where
  toJSON = genericToJSON shareOptions

instance FromJSON ShareView where
  parseJSON = genericParseJSON shareOptions

instance ToSchema ShareView where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions shareOptions)

data PublicationShareView = PublicationShareView
  { publication :: !Text,
    title :: !(Maybe Text),
    share :: !Text,
    audience :: !ShareAudience,
    revision :: !(Maybe Text),
    followCurrent :: !Bool,
    note :: !(Maybe Text),
    creator :: !Text,
    createdAt :: !UTCTime,
    expiresAt :: !UTCTime,
    status :: !ShareStatus,
    revokedAt :: !(Maybe UTCTime)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data LabelView = LabelView
  { label :: !Text,
    revision :: !Text,
    sequence :: !Int64
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)
