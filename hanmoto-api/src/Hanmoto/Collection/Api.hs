{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Collection.Api where

import Control.Lens ((&), (?~))
import Data.Aeson (FromJSON, ToJSON (..))
import Data.Int (Int64)
import Data.OpenApi (NamedSchema (..), OpenApiType (..), OpenApiTypeValue (..), ToSchema (..), enum_, type_)
import Data.Text (Text)
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Hanmoto.Api.Page (Paged)
import Hanmoto.Api.Publication
import Hanmoto.Collection.Activity (CollectionActivityKind, collectionKindText)
import Relay.Pagination.Servant (RelayPage)
import Servant.API (Capture, Capture', JSON, Lenient, NamedRoutes, Optional, QueryParam', ReqBody, StdMethod (..), (:-), (:>))
import Web.HttpApiData (FromHttpApiData (..), ToHttpApiData (..))

data CollectionSort = SortUpdated | SortTitle
  deriving stock (Eq, Show, Bounded, Enum)

instance ToHttpApiData CollectionSort where
  toUrlPiece SortUpdated = "updated"
  toUrlPiece SortTitle = "title"

instance FromHttpApiData CollectionSort where
  parseUrlPiece "updated" = Right SortUpdated
  parseUrlPiece "title" = Right SortTitle
  parseUrlPiece _ = Left "Expected updated or title"

data CollectionDraft = CollectionDraft {title :: !Text, description :: !(Maybe Text)}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data CollectionSummary = CollectionSummary
  { collection :: !Text,
    title :: !Text,
    description :: !(Maybe Text),
    owner :: !Text,
    createdAt :: !UTCTime,
    updatedAt :: !UTCTime,
    publicationCount :: !Int64
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

defaultSuggestionLimit, maxSuggestionLimit :: Int
defaultSuggestionLimit = 10
maxSuggestionLimit = 20

data CollectionSuggestion = CollectionSuggestion {collection :: !Text, title :: !Text, owner :: !Text}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data CollectionSuggestions = CollectionSuggestions {suggestions :: ![CollectionSuggestion], hasMore :: !Bool}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data CollectionDetail = CollectionDetail {summary :: !CollectionSummary, capabilities :: ![Text]}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data CollectionResult = CollectionResult {collection :: !Text, changed :: !Bool}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

newtype CollectionActivityKindWire = CollectionActivityKindWire CollectionActivityKind
  deriving stock (Eq, Show)
  deriving newtype (FromJSON, ToJSON)

instance ToSchema CollectionActivityKindWire where
  declareNamedSchema _ = pure (NamedSchema (Just "CollectionActivityKindWire") (mempty & type_ ?~ OpenApiTypeSingle OpenApiString & enum_ ?~ map (toJSON . collectionKindText) [minBound .. maxBound]))

data CollectionActivityEntry = CollectionActivityEntry
  {activity :: !Text, kind :: !CollectionActivityKindWire, recordedAt :: !UTCTime, actor :: !Text, agentSession :: !(Maybe Text), administrative :: !Bool, title :: !(Maybe Text), roleChanges :: !(Maybe [RoleChangeView]), owner :: !(Maybe Text), publication :: !(Maybe Text)}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data CollectionsRoutes mode = CollectionsRoutes
  { list :: mode :- Credentials (RelayPage 20 100 :> QueryParam' '[Optional, Lenient] "relation" PublicationRelationFilter :> QueryParam' '[Optional, Lenient] "q" Text :> QueryParam' '[Optional, Lenient] "sort" CollectionSort :> Paged 'GET "Collections visible to the caller" CollectionSummary),
    suggestions :: mode :- "suggestions" :> Credentials (QueryParam' '[Optional, Lenient] "q" Text :> QueryParam' '[Optional, Lenient] "relation" PublicationRelationFilter :> QueryParam' '[Optional, Lenient] "limit" Int :> Reply 'GET "Collection names matching the text" CollectionSuggestions),
    collection :: mode :- Capture "collection" Text :> NamedRoutes CollectionRoutes
  }
  deriving stock (Generic)

data CollectionRoutes mode = CollectionRoutes
  { create :: mode :- Retriable (ReqBody '[JSON] CollectionDraft :> Reply 'PUT "Collection created" CollectionResult),
    detail :: mode :- Credentials (Reply 'GET "Collection details" CollectionDetail),
    rename :: mode :- Retriable (ReqBody '[JSON] CollectionDraft :> Reply 'PATCH "Collection renamed" CollectionResult),
    delete :: mode :- Retriable (Reply 'DELETE "Collection deleted" CollectionResult),
    listRoles :: mode :- "roles" :> Capture' '[Lenient] "role" RoleName :> Credentials (RelayPage 20 100 :> Paged 'GET "Holders of a collection role" RoleAssignment),
    setRole :: mode :- "roles" :> Retriable (ReqBody '[JSON] RoleRequest :> Reply 'PUT "Collection role set" CollectionResult),
    transfer :: mode :- "owner" :> Retriable (ReqBody '[JSON] TransferOwnership :> Reply 'PUT "Collection owner transferred" CollectionResult),
    activity :: mode :- "activity" :> Credentials (RelayPage 20 100 :> Paged 'GET "Collection activity, newest first" CollectionActivityEntry)
  }
  deriving stock (Generic)
