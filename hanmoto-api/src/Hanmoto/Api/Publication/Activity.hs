{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Api.Publication.Activity
  ( ActivityEntry (..),
    ActivityKindWire (..),
    ActivityKindParam (..),
    RoleChangeView (..),
  )
where

import Control.Lens ((&), (?~))
import Data.Aeson (FromJSON (..), Options (..), ToJSON (..), defaultOptions, genericParseJSON, genericToJSON)
import Data.Int (Int64)
import Data.OpenApi (NamedSchema (..), OpenApiType (..), OpenApiTypeValue (..), Schema, ToParamSchema (..), ToSchema (..), enum_, fromAesonOptions, genericDeclareNamedSchema, type_)
import Data.Text (Text)
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Hanmoto.Api.Publication.Access (ShareAudience)
import Hanmoto.Publication.Activity (ActivityKind, kindText)
import Web.HttpApiData (FromHttpApiData (..), ToHttpApiData (..))

newtype ActivityKindWire = ActivityKindWire ActivityKind
  deriving stock (Eq, Show)
  deriving newtype (FromJSON, ToJSON)

instance ToSchema ActivityKindWire where
  declareNamedSchema _ = pure (NamedSchema (Just "ActivityKindWire") kindSchema)

newtype ActivityKindParam = ActivityKindParam Text

-- Defer validation to the paginated handler so every invalid kind uses the
-- one documented Relay 400 body.
instance FromHttpApiData ActivityKindParam where
  parseUrlPiece = Right . ActivityKindParam

instance ToHttpApiData ActivityKindParam where
  toUrlPiece (ActivityKindParam name) = name

instance ToParamSchema ActivityKindParam where
  toParamSchema _ = kindSchema

kindSchema :: Schema
kindSchema =
  mempty
    & type_ ?~ OpenApiTypeSingle OpenApiString
    & enum_ ?~ map (toJSON . kindText) [minBound .. maxBound]

data RoleChangeView = RoleChangeView
  { principal :: !Text,
    role :: !Text,
    present :: !Bool
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data ActivityEntry = ActivityEntry
  { activity :: !Text,
    kind :: !ActivityKindWire,
    recordedAt :: !UTCTime,
    actor :: !Text,
    administrative :: !Bool,
    agentSession :: !(Maybe Text),
    revision :: !(Maybe Text),
    sequence :: !(Maybe Int64),
    title :: !(Maybe Text),
    label :: !(Maybe Text),
    reason :: !(Maybe Text),
    replacement :: !(Maybe Text),
    setCurrent :: !(Maybe Bool),
    owner :: !(Maybe Text),
    share :: !(Maybe Text),
    audience :: !(Maybe ShareAudience),
    expiresAt :: !(Maybe UTCTime),
    roleChanges :: !(Maybe [RoleChangeView]),
    project :: !(Maybe Text),
    slug :: !(Maybe Text),
    analyticsEnabled :: !(Maybe Bool),
    collection :: !(Maybe Text),
    previousCollection :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)

activityOptions :: Options
activityOptions = defaultOptions {omitNothingFields = True}

instance ToJSON ActivityEntry where
  toJSON = genericToJSON activityOptions

instance FromJSON ActivityEntry where
  parseJSON = genericParseJSON activityOptions

instance ToSchema ActivityEntry where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions activityOptions)
