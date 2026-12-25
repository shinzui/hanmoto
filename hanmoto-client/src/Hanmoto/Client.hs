module Hanmoto.Client (serviceClient, collectionClient, publicationClient) where

import Data.Text (Text)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Publication (ManagementRoutes (..), PublicationRoutes)
import Hanmoto.Collection.Api (CollectionRoutes, CollectionsRoutes (..))
import Servant.Client (ClientM)
import Servant.Client.Generic (AsClientT, genericClient)

serviceClient :: ServiceApi (AsClientT ClientM)
serviceClient = genericClient

collectionClient :: Text -> CollectionRoutes (AsClientT ClientM)
collectionClient = serviceClient.collections.collection

publicationClient :: Text -> PublicationRoutes (AsClientT ClientM)
publicationClient = serviceClient.management.publication
