{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Session.Api (SessionRoutes (..), SessionView (..)) where

import Data.Aeson (FromJSON, ToJSON)
import Data.OpenApi (ToSchema)
import Data.Text (Text)
import GHC.Generics (Generic)
import Hanmoto.Api.Publication (Credentials, Reply)
import Servant.API (StdMethod (GET), (:-))

data SessionRoutes mode = SessionRoutes
  { current :: mode :- Credentials (Reply 'GET "The authenticated caller" SessionView)
  }
  deriving stock (Generic)

data SessionView = SessionView
  { subject :: !Text,
    kind :: !Text,
    accountableOwner :: !(Maybe Text),
    -- | Clients ignore capability names they do not recognize.
    capabilities :: ![Text]
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)
