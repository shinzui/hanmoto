module Hanmoto.Server.App (serviceServer, mkApp, mkAppWithManagement) where

import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Server.Management (Management, managementServer)
import Network.Wai (Application)
import Servant.Health (ProbeCheck, healthServer)
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT, genericServe)

serviceServer :: ProbeCheck -> ProbeCheck -> ServiceApi (AsServerT Handler)
serviceServer = serveRoutes Nothing

serveRoutes :: Maybe Management -> ProbeCheck -> ProbeCheck -> ServiceApi (AsServerT Handler)
serveRoutes settings liveCheck readyCheck =
  ServiceApi {health = healthServer liveCheck readyCheck, management = managementServer settings}

-- Checks and production policy are supplied by the caller.
mkApp :: ProbeCheck -> ProbeCheck -> IO Application
mkApp liveCheck readyCheck = pure (genericServe (serviceServer liveCheck readyCheck))

mkAppWithManagement :: Management -> ProbeCheck -> ProbeCheck -> IO Application
mkAppWithManagement settings liveCheck readyCheck = pure (genericServe (serveRoutes (Just settings) liveCheck readyCheck))
