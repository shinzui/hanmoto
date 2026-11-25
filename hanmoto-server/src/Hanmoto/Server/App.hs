module Hanmoto.Server.App (serviceServer, mkApp, mkAppWithManagement) where

import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Server.GuestShell (guestShell)
import Hanmoto.Server.Management (Management (..), ViewGrantConfig (..), managementServer)
import Hanmoto.Server.Viewer (serveViewer)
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
mkApp liveCheck readyCheck = pure (protectManagement (genericServe (serviceServer liveCheck readyCheck)))

mkAppWithManagement :: Management -> ProbeCheck -> ProbeCheck -> IO Application
mkAppWithManagement settings liveCheck readyCheck =
  case settings.shareLinks of
    Just shares -> ($ viewer) <$> guestShell settings shares
    Nothing -> pure viewer
  where
    application = protectManagement (genericServe (serveRoutes (Just settings) liveCheck readyCheck))
    viewer = case settings.viewGrants of
      Just grants -> serveViewer grants.domain application
      Nothing -> application

protectManagement :: Application -> Application
protectManagement application request respond =
  case pathInfo request of
    "v1" : "publications" : _ ->
      application request (respond . mapResponseHeaders (("Cache-Control", "private, no-store") :) . mapResponseHeaders (("Referrer-Policy", "no-referrer") :))
    _ -> application request respond
