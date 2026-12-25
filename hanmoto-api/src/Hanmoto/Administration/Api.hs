{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Administration.Api
  ( AdministrationRoutes (..),
    AdminPublicationSummary (..),
    AdministratorView (..),
    CatalogStatus (..),
  )
where

import Control.Lens ((&), (?~))
import Data.Aeson (FromJSON, ToJSON, toJSON)
import Data.Int (Int64)
import Data.OpenApi (OpenApiType (..), OpenApiTypeValue (..), ToParamSchema (..), ToSchema, enum_, type_)
import Data.Text (Text)
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Hanmoto.Api.Page (Paged)
import Hanmoto.Api.Publication (CollectionRef, Credentials, CurrentRevisionSummary)
import Hanmoto.Api.Publication.Access (PublicationShareView, ShareAudience, ShareStatusFilter)
import Relay.Pagination.Servant (RelayPage)
import Servant.API (Lenient, Optional, QueryParam', StdMethod (GET), (:-), (:>))
import Web.HttpApiData (FromHttpApiData (..), ToHttpApiData (..))

data AdministrationRoutes mode = AdministrationRoutes
  { publications ::
      mode
        :- "publications"
          :> Credentials
               ( RelayPage 20 100
                   :> QueryParam' '[Optional, Lenient] "status" CatalogStatus
                   :> QueryParam' '[Optional, Lenient] "owner" Text
                   :> QueryParam' '[Optional, Lenient] "q" Text
                   :> Paged 'GET "Every publication in the deployment" AdminPublicationSummary
               ),
    shares ::
      mode
        :- "shares"
          :> Credentials
               ( RelayPage 20 100
                   :> QueryParam' '[Optional, Lenient] "status" ShareStatusFilter
                   :> QueryParam' '[Optional, Lenient] "owner" Text
                   :> QueryParam' '[Optional, Lenient] "publication" Text
                   :> QueryParam' '[Optional, Lenient] "audience" ShareAudience
                   :> Paged 'GET "Every issued share link in the deployment" PublicationShareView
               ),
    administrators ::
      mode :- "administrators" :> Credentials (RelayPage 20 100 :> Paged 'GET "Deployment administrators" AdministratorView)
  }
  deriving stock (Generic)

data AdminPublicationSummary = AdminPublicationSummary
  { publication :: !Text,
    title :: !(Maybe Text),
    description :: !(Maybe Text),
    status :: !Text,
    owner :: !(Maybe Text),
    createdAt :: !UTCTime,
    updatedAt :: !UTCTime,
    current :: !(Maybe CurrentRevisionSummary),
    revisionCount :: !Int64,
    collection :: !(Maybe CollectionRef)
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data AdministratorView = AdministratorView
  { subject :: !Text,
    kind :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data CatalogStatus = CatalogActive | CatalogArchived | CatalogErased
  deriving stock (Eq, Show, Enum, Bounded)

instance ToHttpApiData CatalogStatus where
  toUrlPiece = \case
    CatalogActive -> "active"
    CatalogArchived -> "archived"
    CatalogErased -> "erased"

instance FromHttpApiData CatalogStatus where
  parseUrlPiece = \case
    "active" -> Right CatalogActive
    "archived" -> Right CatalogArchived
    "erased" -> Right CatalogErased
    _ -> Left "Expected active, archived or erased"

instance ToParamSchema CatalogStatus where
  toParamSchema _ =
    mempty
      & type_ ?~ OpenApiTypeSingle OpenApiString
      & enum_ ?~ map (toJSON . toUrlPiece) ([minBound .. maxBound] :: [CatalogStatus])
