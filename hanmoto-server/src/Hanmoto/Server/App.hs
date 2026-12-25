module Hanmoto.Server.App (serviceServer, mkApp, mkAppWithManagement, mkAppWithBrowser) where

import Data.Aeson (encode, object, (.=))
import Data.KindID qualified as KindID
import Hanmoto.Administration.Handler (administrationServer)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Collection.Handler (collectionServer)
import Hanmoto.Events.Handler (eventServer)
import Hanmoto.Indexing.Handler (indexingServer)
import Hanmoto.Publication.Analytics (verifyPolicyAuthorization)
import Hanmoto.Publication.Store (AnalyticsPolicy (..), readAnalytics)
import Hanmoto.Server.BrowserSession (BrowserSession, browserRoutes, memberPage)
import Hanmoto.Server.Cors (managementCors)
import Hanmoto.Server.GuestShell (guestShell)
import Hanmoto.Server.Management (Management (..), ViewGrantConfig (..), creatorShares, managementServer)
import Hanmoto.Server.MemberUi (serveMemberUi)
import Hanmoto.Server.Problem (problemFormatters, problemMiddleware)
import Hanmoto.Server.Viewer (serveMemberViewer, serveViewer)
import Hanmoto.Session.Handler (sessionServer)
import Network.HTTP.Types (hAuthorization, hCacheControl, hContentType, methodGet, status200, status304, status401, status404, status503)
import Network.Wai (Application, mapResponseHeaders, pathInfo, requestHeaders, requestMethod, responseLBS, responseStatus)
import Servant.Health (ProbeCheck, healthServer)
import Servant.Server (Context (..), Handler)
import Servant.Server.Generic (AsServerT, genericServeTWithContext)

serviceServer :: ProbeCheck -> ProbeCheck -> ServiceApi (AsServerT Handler)
serviceServer = serveRoutes Nothing

serveRoutes :: Maybe Management -> ProbeCheck -> ProbeCheck -> ServiceApi (AsServerT Handler)
serveRoutes settings liveCheck readyCheck =
  ServiceApi
    { health = healthServer liveCheck readyCheck,
      collections = collectionServer settings,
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
  analyticsPolicy settings . managementCors settings.allowedOrigins <$> case settings.shareLinks of
    Just shares -> ($ viewer) <$> guestShell settings shares
    Nothing -> pure viewer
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

-- Keep this workload endpoint outside browser routes and management CORS.
analyticsPolicy :: Management -> Application -> Application
analyticsPolicy settings@Management {database} downstream request respond =
  case pathInfo request of
    ["internal", "publications", raw, "analytics"] | requestMethod request == methodGet ->
      case settings.analyticsReader of
        Nothing -> empty status404
        Just reader
          | Just authorization <- lookup hAuthorization (requestHeaders request),
            verifyPolicyAuthorization reader authorization ->
              case KindID.parseText @"pub" raw of
                Left _ -> empty status404
                Right publication -> do
                  result <- database (readAnalytics publication)
                  case result of
                    Left _ -> empty status503
                    Right Nothing -> empty status404
                    Right (Just policy) ->
                      respond $
                        responseLBS status200 ((hContentType, "application/json") : cache) $
                          encode (object ["analyticsEnabled" .= policy.enabled, "enabledForMicros" .= policy.enabledForMicros])
          | otherwise -> empty status401
    "internal" : _ -> empty status404
    _ -> downstream request respond
  where
    cache = [("Cache-Control", "no-store")]
    empty status = respond (responseLBS status cache "")

managementApplication :: ServiceApi (AsServerT Handler) -> Application
managementApplication = protectManagement . problemMiddleware . flip (genericServeTWithContext id) (problemFormatters :. EmptyContext)

protectManagement :: Application -> Application
protectManagement application request respond =
  case pathInfo request of
    "v1" : _ -> application request $ \response ->
      let cache = case pathInfo request of
            ["v1", "publications", _, "revisions", _, "thumbnail"]
              | responseStatus response `elem` [status200, status304] -> "private, no-cache"
            _ -> "private, no-store"
       in respond $
            mapResponseHeaders
              (\headers -> (hCacheControl, cache) : ("Referrer-Policy", "no-referrer") : filter ((/= hCacheControl) . fst) headers)
              response
    _ -> application request respond
