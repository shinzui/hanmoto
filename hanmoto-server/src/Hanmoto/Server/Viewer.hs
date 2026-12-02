{-# LANGUAGE TemplateHaskell #-}

module Hanmoto.Server.Viewer (serveViewer, serveMemberViewer) where

import Data.Bool (bool)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.FileEmbed (embedFile, makeRelativeToProject)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Publication.Grant (ContentDomain, publicationOrigin)
import Hanmoto.Publication.Identity (PublicationId, parseRevisionId)
import Hanmoto.Server.Chrome (serveFont, themeStyle)
import Network.HTTP.Types
import Network.Wai

-- The shell is public and contains only the route's untrusted identifiers.
-- Management performs every data read and issues the grant after authorization.
serveViewer :: ContentDomain -> Middleware
serveViewer domain = viewer domain False id

serveMemberViewer :: ContentDomain -> Middleware -> Middleware
serveMemberViewer domain = viewer domain True

viewer :: ContentDomain -> Bool -> Middleware -> Middleware
viewer domain member authenticate application request respond =
  case pathInfo request of
    ["publications", publication] -> shell publication Nothing
    ["publications", publication, "revisions", revision] -> shell publication (Just revision)
    ["viewer", "viewer.js"] -> asset "text/javascript; charset=utf-8" viewerScript
    ["viewer", "viewer.css"] -> asset "text/css; charset=utf-8" viewerStyle
    ["viewer", "theme.css"] -> asset "text/css; charset=utf-8" themeStyle
    ["viewer", "paper-mono.woff2"] -> serveFont request respond
    _ -> application request respond
  where
    shell raw revision = case parseRoute raw revision of
      Just publication ->
        let origin = encodeUtf8 (publicationOrigin domain publication)
            (before, markerAndAfter) = Bytes.breakSubstring originMarker viewerHtml
            (middle, memberAndAfter) = Bytes.breakSubstring memberMarker (Bytes.drop (Bytes.length originMarker) markerAndAfter)
            page = before <> origin <> middle <> bool "false" "true" member <> Bytes.drop (Bytes.length memberMarker) memberAndAfter
         in authenticate (\_ callback -> sendWith callback status200 [(hContentType, "text/html; charset=utf-8")] origin page) request respond
      Nothing -> send status404 [(hContentType, "text/plain; charset=utf-8")] "'none'" "Publication link unavailable"
    asset media = send status200 [(hContentType, media)] "'none'"
    send = sendWith respond
    sendWith callback status extra frameSource body
      | method == methodGet = callback (responseLBS status (extra <> securityHeaders frameSource) (Lazy.fromStrict body))
      | method == methodHead = callback (responseLBS status (extra <> securityHeaders frameSource) "")
      | otherwise = callback (responseLBS status405 (("Allow", "GET, HEAD") : securityHeaders "'none'") "")
    method = requestMethod request

parseRoute :: Text -> Maybe Text -> Maybe PublicationId
parseRoute raw revision = do
  _ <- traverse (either (const Nothing) Just . parseRevisionId) revision
  either (const Nothing) Just (KindID.parseText @"pub" raw)

securityHeaders :: ByteString -> ResponseHeaders
securityHeaders frameSource =
  [ (hCacheControl, "private, no-store"),
    ("Referrer-Policy", "no-referrer"),
    ("X-Content-Type-Options", "nosniff"),
    ("Cross-Origin-Opener-Policy", "same-origin"),
    ("Cross-Origin-Resource-Policy", "same-origin"),
    ( "Content-Security-Policy",
      "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; connect-src 'self'; frame-src "
        <> frameSource
        <> "; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
    )
  ]

memberMarker, originMarker :: ByteString
memberMarker = "__MEMBER_MODE__"
originMarker = "__CONTENT_ORIGIN__"

viewerHtml, viewerScript, viewerStyle :: ByteString
viewerHtml = $(makeRelativeToProject "viewer/index.html" >>= embedFile)
viewerScript = $(makeRelativeToProject "viewer/viewer.js" >>= embedFile)
viewerStyle = $(makeRelativeToProject "viewer/viewer.css" >>= embedFile)
