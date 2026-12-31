{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Administration.Api
  ( AdministrationRoutes (..),
    AdminPublicationSummary (..),
    AdministratorView (..),
    CatalogStatus (..),
    EnrollmentRequest (..),
    EnrollmentResult (..),
    EnrollmentEntry (..),
    EnrollmentOutcome (..),
    MemberAccessView (..),
  )
where

import Control.Lens ((&), (?~))
import Data.Aeson (FromJSON (..), Options (..), ToJSON (..), defaultOptions, genericParseJSON, genericToJSON)
import Data.Int (Int64)
import Data.OpenApi (OpenApiType (..), OpenApiTypeValue (..), ToParamSchema (..), ToSchema (..), enum_, fromAesonOptions, genericDeclareNamedSchema, type_)
import Data.Text (Text)
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Hanmoto.Api.Page (Paged)
import Hanmoto.Api.Publication (CollectionRef, Credentials, CurrentRevisionSummary, Reply)
import Hanmoto.Api.Publication.Access (PublicationShareView, ShareAudience, ShareStatusFilter)
import Relay.Pagination.Servant (RelayPage)
import Servant.API (Capture, JSON, Lenient, Optional, QueryParam', ReqBody, StdMethod (GET, PUT), (:-), (:>))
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
      mode :- "administrators" :> Credentials (RelayPage 20 100 :> Paged 'GET "Deployment administrators" AdministratorView),
    enroll ::
      mode :- "members" :> Credentials (ReqBody '[JSON] EnrollmentRequest :> Reply 'PUT "Members enrolled" EnrollmentResult),
    memberAccess ::
      mode :- "members" :> Capture "member" Text :> Credentials (Reply 'GET "A person's deployment access" MemberAccessView)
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

-- | People to enroll, by Shomei user ID. One request carries 1 to 100 of them.
newtype EnrollmentRequest = EnrollmentRequest {subjects :: [Text]}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

-- | One entry per distinct requested ID, in the order they were first given.
newtype EnrollmentResult = EnrollmentResult {results :: [EnrollmentEntry]}
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

data EnrollmentEntry = EnrollmentEntry
  { subject :: !Text,
    outcome :: !EnrollmentOutcome
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

-- | 'AlreadyMember' means a direct membership existed. Access through a team
-- alone does not count, and enrolling such a person reports 'Enrolled'.
data EnrollmentOutcome = Enrolled | AlreadyMember | InvalidSubject
  deriving stock (Eq, Show, Enum, Bounded, Generic)

outcomeOptions :: Options
outcomeOptions =
  defaultOptions
    { constructorTagModifier = \case
        "Enrolled" -> "enrolled"
        "AlreadyMember" -> "already_member"
        "InvalidSubject" -> "invalid"
        name -> name
    }

instance ToJSON EnrollmentOutcome where
  toJSON = genericToJSON outcomeOptions

instance FromJSON EnrollmentOutcome where
  parseJSON = genericParseJSON outcomeOptions

instance ToSchema EnrollmentOutcome where
  declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions outcomeOptions)

-- | Whether a person may use this deployment, and on what basis.
data MemberAccessView = MemberAccessView
  { subject :: !Text,
    access :: !Bool,
    direct :: !Bool,
    viaTeam :: !Bool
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
