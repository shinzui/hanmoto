module Hanmoto.Server.App (serviceServer, mkApp, mkAppWithManagement, mkAppWithBrowser) where

import Hanmoto.Administration.Handler (administrationServer)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Events.Handler (eventServer)
import Hanmoto.Indexing.Handler (indexingServer)
import Hanmoto.Server.BrowserSession (BrowserSession, browserRoutes, memberPage)
import Hanmoto.Server.Cors (managementCors)
import Hanmoto.Server.GuestShell (guestShell)
import Hanmoto.Server.Management (Management (..), ViewGrantConfig (..), creatorShares, managementServer)
import Hanmoto.Server.MemberUi (serveMemberUi)
import Hanmoto.Server.Problem (problemFormatters, problemMiddleware)
import Hanmoto.Server.Viewer (serveMemberViewer, serveViewer)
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
      shares = creatorShares settings,
      session = sessionServer settings,
      administration = administrationServer settings,
      indexing = indexingServer settings,
      events = eventServer settings
    }

-- Checks and production policy are supplied by the caller.
mkApp :: ProbeCheck -> ProbeCheck -> IO Application
mkApp liveCheck readyCheck = pure (managementApplication (serviceServer liveCheck readyCheck))

mkAppWithManagement :: Management -> ProbeCheck -> ProbeCheck -> IO Application
mkAppWithManagement = mkAppWithBrowser Nothing

mkAppWithBrowser :: Maybe BrowserSession -> Management -> ProbeCheck -> ProbeCheck -> IO Application
mkAppWithBrowser browser settings liveCheck readyCheck =
  case settings.shareLinks of
    Just shares -> (managementCors settings.allowedOrigins . ($ viewer)) <$> guestShell settings shares
    Nothing -> pure (managementCors settings.allowedOrigins viewer)
  where
    native = managementApplication (serveRoutes (Just settings) liveCheck readyCheck)
    application = case browser of
      Just session -> serveMemberUi (memberPage session settings) (browserRoutes session settings native)
      Nothing -> native
    viewer = case settings.viewGrants of
      Just grants ->
        case browser of
          Just session -> serveMemberViewer grants.domain (memberPage session settings) application
          Nothing -> serveViewer grants.domain application
      Nothing -> application

managementApplication :: ServiceApi (AsServerT Handler) -> Application
managementApplication = protectManagement . problemMiddleware . flip (genericServeTWithContext id) (problemFormatters :. EmptyContext)

protectManagement :: Application -> Application
protectManagement application request respond =
  case pathInfo request of
    "v1" : _ ->
      application request (respond . mapResponseHeaders (("Cache-Control", "private, no-store") :) . mapResponseHeaders (("Referrer-Policy", "no-referrer") :))
    _ -> application request respond
