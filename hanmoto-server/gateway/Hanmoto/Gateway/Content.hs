module Hanmoto.Gateway.Content (requestedFile, embeddableAsset, contentHeaders, representationHeaders) where

import Control.Monad (unless)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.List (find)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Publication.Manifest
import Network.HTTP.Types (ResponseHeaders, hContentType)

requestedFile :: Manifest -> [Text] -> Maybe ManifestFile
requestedFile manifest segments = do
  unless (all (\segment -> not (Text.null segment || Text.any (\c -> c == '/' || c == '\\') segment)) segments) Nothing
  wanted <- relativePath (Text.intercalate "/" segments)
  find ((== wanted) . (.path)) (manifestFiles manifest)

representationHeaders :: ManifestFile -> Bool -> ResponseHeaders
representationHeaders file isEntry =
  [(hContentType, if isEntry then "text/html; charset=utf-8" else encodeUtf8 media)]
    <> [("Access-Control-Allow-Origin", "null") | embeddableAsset media || media == "application/json"]
  where
    media = mediaTypeText file.media

-- Opaque sandbox origins cannot load no-CORS assets under same-site CORP.
-- Only manifest-declared, grant-checked asset representations need the exception.
embeddableAsset :: Text -> Bool
embeddableAsset media =
  media `elem` ["text/css", "text/javascript", "application/javascript"]
    || any (`Text.isPrefixOf` media) ["font/", "image/", "audio/", "video/"]

contentHeaders :: [Text] -> Maybe Text -> ByteString -> ByteString -> ResponseHeaders
contentHeaders shells origin caching resourcePolicy =
  [ ("Content-Security-Policy", security),
    ("X-Content-Type-Options", "nosniff"),
    ("Referrer-Policy", "no-referrer"),
    ("Cross-Origin-Opener-Policy", "same-origin"),
    ("Cross-Origin-Resource-Policy", resourcePolicy),
    ("Permissions-Policy", "camera=(), microphone=(), geolocation=(), payment=(), usb=(), serial=(), display-capture=()"),
    ("Cache-Control", caching)
  ]
  where
    allowed = maybe "'none'" encodeUtf8 origin
    frameAncestors = Bytes.intercalate " " (map encodeUtf8 shells)
    security =
      Bytes.intercalate
        "; "
        [ "default-src 'none'",
          "sandbox allow-scripts",
          "base-uri 'self'",
          "form-action 'none'",
          "frame-ancestors " <> frameAncestors,
          "script-src 'unsafe-inline' " <> allowed <> " data: blob:",
          "style-src 'unsafe-inline' " <> allowed <> " data: blob:",
          "font-src " <> allowed <> " data: blob:",
          "img-src " <> allowed <> " data: blob:",
          "media-src " <> allowed <> " data: blob:",
          "connect-src " <> allowed
        ]
