module Hanmoto.Client (serviceClient, publicationClient) where

import Data.Text (Text)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Publication (ManagementRoutes (..), PublicationRoutes)
import Servant.Client (ClientM)
import Servant.Client.Generic (AsClientT, genericClient)

serviceClient :: ServiceApi (AsClientT ClientM)
serviceClient = genericClient

publicationClient :: Text -> PublicationRoutes (AsClientT ClientM)
publicationClient = serviceClient.management.publication
