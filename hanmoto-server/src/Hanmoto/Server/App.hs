module Hanmoto.Server.App (serviceServer, mkApp, mkAppWithManagement) where

import Hanmoto.Administration.Handler (administrationServer)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Server.Cors (managementCors)
import Hanmoto.Server.GuestShell (guestShell)
import Hanmoto.Server.Management (Management (..), ViewGrantConfig (..), managementServer)
import Hanmoto.Server.Problem (problemFormatters, problemMiddleware)
import Hanmoto.Server.Viewer (serveViewer)
import Hanmoto.Session.Handler (sessionServer)
import Network.Wai (Application, mapResponseHeaders, pathInfo)
import Servant.Health (ProbeCheck, healthServer)
import Servant.Server (Context (..), Handler)
import Servant.Server.Generic (AsServerT, genericServeTWithContext)

serviceServer :: ProbeCheck -> ProbeCheck -> ServiceApi (AsServerT Handler)
serviceServer = serveRoutes Nothing

serveRoutes :: Maybe Management -> ProbeCheck -> ProbeCheck -> ServiceApi (AsServerT Handler)
serveRoutes settings liveCheck readyCheck =
  ServiceApi
    { health = healthServer liveCheck readyCheck,
      management = managementServer settings,
      session = sessionServer settings,
      administration = administrationServer settings
    }

-- Checks and production policy are supplied by the caller.
mkApp :: ProbeCheck -> ProbeCheck -> IO Application
mkApp liveCheck readyCheck = pure (managementApplication (serviceServer liveCheck readyCheck))

mkAppWithManagement :: Management -> ProbeCheck -> ProbeCheck -> IO Application
mkAppWithManagement settings liveCheck readyCheck =
  case settings.shareLinks of
    Just shares -> (managementCors settings.allowedOrigins . ($ viewer)) <$> guestShell settings shares
    Nothing -> pure (managementCors settings.allowedOrigins viewer)
  where
    application = managementApplication (serveRoutes (Just settings) liveCheck readyCheck)
    viewer = case settings.viewGrants of
      Just grants -> serveViewer grants.domain application
      Nothing -> application

managementApplication :: ServiceApi (AsServerT Handler) -> Application
managementApplication = protectManagement . problemMiddleware . flip (genericServeTWithContext id) (problemFormatters :. EmptyContext)

protectManagement :: Application -> Application
protectManagement application request respond =
  case pathInfo request of
    "v1" : _ ->
      application request (respond . mapResponseHeaders (("Cache-Control", "private, no-store") :) . mapResponseHeaders (("Referrer-Policy", "no-referrer") :))
    _ -> application request respond
