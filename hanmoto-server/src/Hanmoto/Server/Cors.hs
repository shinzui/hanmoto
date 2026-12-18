module Hanmoto.Server.Cors (managementCors, allowedRequestHeaders, exposedResponseHeaders) where

import Data.ByteString qualified as Bytes
import Data.CaseInsensitive qualified as CI
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Server.Problem (problemResponse)
import Network.HTTP.Types (HeaderName, hAuthorization, hContentType, methodOptions, status204)
import Network.Wai (Middleware, mapResponseHeaders, pathInfo, requestHeaders, requestMethod, responseLBS)

allowedRequestHeaders :: [HeaderName]
allowedRequestHeaders = [hAuthorization, hContentType, "Idempotency-Key", "X-En-Biscuit", "If-None-Match"]

exposedResponseHeaders :: [HeaderName]
exposedResponseHeaders = ["WWW-Authenticate", "Retry-After", "ETag"]

managementCors :: [Text] -> Middleware
managementCors [] application request respond = application request respond
managementCors origins application request respond =
  case pathInfo request of
    "v1" : _
      | preflight -> case allowedOrigin of
          Just origin ->
            respond $
              responseLBS
                status204
                ( originHeaders origin
                    <> [ ("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE"),
                         ("Access-Control-Allow-Headers", headerList allowedRequestHeaders),
                         ("Access-Control-Max-Age", "600")
                       ]
                )
                ""
          Nothing ->
            respond (problemResponse Problems.corsOriginDenied "The browser origin is not allowed for this API" varyOrigin)
      | otherwise ->
          application request $
            respond . mapResponseHeaders ((maybe varyOrigin actualHeaders allowedOrigin) <>)
    _ -> application request respond
  where
    varyOrigin = [("Vary", "Origin")]
    allowed = map encodeUtf8 origins
    accepted origin
      | origin `elem` allowed = Just origin
      | otherwise = Nothing
    allowedOrigin = lookup "Origin" (requestHeaders request) >>= accepted
    preflight =
      requestMethod request == methodOptions
        && any ((== "Access-Control-Request-Method") . fst) (requestHeaders request)
    originHeaders origin = ("Access-Control-Allow-Origin", origin) : varyOrigin
    actualHeaders origin = ("Access-Control-Expose-Headers", headerList exposedResponseHeaders) : originHeaders origin
    headerList = Bytes.intercalate ", " . map CI.original
