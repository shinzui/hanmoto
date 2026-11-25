{-# LANGUAGE TemplateHaskell #-}

module Hanmoto.Server.Viewer (serveViewer) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.FileEmbed (embedFile, makeRelativeToProject)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Publication.Grant (ContentDomain, publicationOrigin)
import Hanmoto.Publication.Identity (PublicationId, parseRevisionId)
import Network.HTTP.Types
import Network.Wai

-- The shell is public and contains only the route's untrusted identifiers.
-- Management performs every data read and issues the grant after authorization.
serveViewer :: ContentDomain -> Middleware
serveViewer domain application request respond =
  case pathInfo request of
    ["publications", publication] -> shell publication Nothing
    ["publications", publication, "revisions", revision] -> shell publication (Just revision)
    ["viewer", "viewer.js"] -> asset "text/javascript; charset=utf-8" viewerScript
    ["viewer", "viewer.css"] -> asset "text/css; charset=utf-8" viewerStyle
    _ -> application request respond
  where
    shell raw revision = case parseRoute raw revision of
      Just publication ->
        let origin = encodeUtf8 (publicationOrigin domain publication)
            (before, markerAndAfter) = Bytes.breakSubstring originMarker viewerHtml
            page = before <> origin <> Bytes.drop (Bytes.length originMarker) markerAndAfter
         in send status200 [(hContentType, "text/html; charset=utf-8")] origin page
      Nothing -> send status404 [(hContentType, "text/plain; charset=utf-8")] "'none'" "Publication link unavailable"
    asset media = send status200 [(hContentType, media)] "'none'"
    send status extra frameSource body
      | method == methodGet = respond (responseLBS status (extra <> securityHeaders frameSource) (Lazy.fromStrict body))
      | method == methodHead = respond (responseLBS status (extra <> securityHeaders frameSource) "")
      | otherwise = respond (responseLBS status405 (("Allow", "GET, HEAD") : securityHeaders "'none'") "")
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
      "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-src "
        <> frameSource
        <> "; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
    )
  ]

originMarker :: ByteString
originMarker = "__CONTENT_ORIGIN__"

viewerHtml, viewerScript, viewerStyle :: ByteString
viewerHtml = $(makeRelativeToProject "viewer/index.html" >>= embedFile)
viewerScript = $(makeRelativeToProject "viewer/viewer.js" >>= embedFile)
viewerStyle = $(makeRelativeToProject "viewer/viewer.css" >>= embedFile)
