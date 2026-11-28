{-# LANGUAGE DeriveAnyClass #-}

-- | The association feed and resolver for a project index such as Mori.
--
-- Both routes need @can_index@ on the deployment policy. They return identity
-- facts only: no title, description, owner or share facts.
module Hanmoto.Indexing.Api
  ( IndexingRoutes (..),
    AssociationEntry (..),
    IndexedState (..),
    AssociationResolution (..),
    ResolutionStatus (..),
  )
where

import Data.Aeson (FromJSON (..), Options (..), ToJSON (..), camelTo2, defaultOptions, genericParseJSON, genericToEncoding, genericToJSON)
import Data.Int (Int64)
import Data.OpenApi (ToSchema (..), fromAesonOptions, genericDeclareNamedSchema)
import Data.Text (Text)
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Hanmoto.Api.Page (Paged)
import Hanmoto.Api.Publication (Credentials, Reply)
import Relay.Pagination.Servant (RelayPage)
import Servant.API (QueryParam, QueryParam', Required, StdMethod (GET), Strict, (:-), (:>))

data IndexingRoutes mode = IndexingRoutes
  { changes ::
      mode
        :- Credentials (RelayPage 20 100 :> Paged 'GET "Association changes in commit order; resume after the last endCursor" AssociationEntry),
    resolve ::
      mode
        :- "resolve"
          :> Credentials
               ( QueryParam' '[Required, Strict] "project" Text
                   :> QueryParam' '[Required, Strict] "slug" Text
                   :> QueryParam "revision" Int64
                   :> Reply 'GET "The revision a canonical project slug names" AssociationResolution
               )
  }
  deriving stock (Generic)

data IndexedState = Associated | Dissociated | Erased
  deriving stock (Eq, Show, Generic)

-- | One immutable change. Apply entries in order, keyed by publication. A
-- dissociated entry names the association it removes. An erased entry carries
-- no project or slug, and earlier entries for that publication are gone.
data AssociationEntry = AssociationEntry
  { publication :: !Text,
    state :: !IndexedState,
    project :: !(Maybe Text),
    slug :: !(Maybe Text),
    -- | The unpinned publication URI. It grants no access.
    moriUri :: !(Maybe Text),
    lifecycle :: !Text,
    currentRevision :: !(Maybe Text),
    currentSequence :: !(Maybe Int64),
    -- | The grant-free viewer URL for the current revision.
    viewerUrl :: !(Maybe Text),
    recordedAt :: !UTCTime
  }
  deriving stock (Eq, Show, Generic)

data ResolutionStatus = Resolved | Withdrawn | Unknown
  deriving stock (Eq, Show, Generic)

-- | A resolved result names a concrete revision and its grant-free viewer URL.
-- A withdrawn pin names the withdrawn revision and has no URL. Unknown means no
-- association, no such revision or no current revision. Resolution never says
-- whether the caller may view the publication.
data AssociationResolution = AssociationResolution
  { status :: !ResolutionStatus,
    publication :: !(Maybe Text),
    revision :: !(Maybe Text),
    sequence :: !(Maybe Int64),
    current :: !(Maybe Bool),
    lifecycle :: !(Maybe Text),
    viewerUrl :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)

enumOptions :: Options
enumOptions = defaultOptions {constructorTagModifier = camelTo2 '_'}

recordOptions :: Options
recordOptions = defaultOptions {omitNothingFields = True}

instance ToJSON IndexedState where toJSON = genericToJSON enumOptions

instance FromJSON IndexedState where parseJSON = genericParseJSON enumOptions

instance ToSchema IndexedState where declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions enumOptions)

instance ToJSON ResolutionStatus where toJSON = genericToJSON enumOptions

instance FromJSON ResolutionStatus where parseJSON = genericParseJSON enumOptions

instance ToSchema ResolutionStatus where declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions enumOptions)

instance ToJSON AssociationEntry where
  toJSON = genericToJSON recordOptions
  toEncoding = genericToEncoding recordOptions

instance FromJSON AssociationEntry where parseJSON = genericParseJSON recordOptions

instance ToSchema AssociationEntry where declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions recordOptions)

instance ToJSON AssociationResolution where
  toJSON = genericToJSON recordOptions
  toEncoding = genericToEncoding recordOptions

instance FromJSON AssociationResolution where parseJSON = genericParseJSON recordOptions

instance ToSchema AssociationResolution where declareNamedSchema = genericDeclareNamedSchema (fromAesonOptions recordOptions)
