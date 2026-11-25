module Hanmoto.Server.App (serviceServer, mkApp, mkAppWithManagement) where

import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Server.Management (Management, managementServer)
import Network.Wai (Application, mapResponseHeaders, pathInfo)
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
mkApp liveCheck readyCheck = pure (protectViewGrants (genericServe (serviceServer liveCheck readyCheck)))

mkAppWithManagement :: Management -> ProbeCheck -> ProbeCheck -> IO Application
mkAppWithManagement settings liveCheck readyCheck = pure (protectViewGrants (genericServe (serveRoutes (Just settings) liveCheck readyCheck)))

protectViewGrants :: Application -> Application
protectViewGrants application request respond =
  case pathInfo request of
    ["v1", "publications", _, "revisions", _, "view-grant"] ->
      application request (respond . mapResponseHeaders (("Cache-Control", "private, no-store") :) . mapResponseHeaders (("Referrer-Policy", "no-referrer") :))
    _ -> application request respond
