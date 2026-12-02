{-# LANGUAGE TemplateHaskell #-}

-- | The stylesheet and typeface shared by the member catalog and the viewer.
-- Both shells route @/viewer/theme.css@ and @/viewer/paper-mono.woff2@ here, so
-- either can run without the other.
module Hanmoto.Server.Chrome (themeStyle, serveFont) where

import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as Lazy
import Data.FileEmbed (embedFile, makeRelativeToProject)
import Network.HTTP.Types
import Network.Wai

themeStyle :: ByteString
themeStyle = $(makeRelativeToProject "viewer/theme.css" >>= embedFile)

-- Paper Mono v1.000, SIL Open Font License 1.1 (viewer/paper-mono-OFL.txt).
paperMono :: ByteString
paperMono = $(makeRelativeToProject "viewer/paper-mono.woff2" >>= embedFile)

-- The font holds no member data, so browsers may keep it between page loads.
serveFont :: Application
serveFont request respond
  | method == methodGet = respond (responseLBS status200 headers (Lazy.fromStrict paperMono))
  | method == methodHead = respond (responseLBS status200 headers "")
  | otherwise = respond (responseLBS status405 [("Allow", "GET, HEAD")] "")
  where
    method = requestMethod request
    headers =
      [ (hContentType, "font/woff2"),
        (hCacheControl, "public, max-age=604800"),
        ("X-Content-Type-Options", "nosniff"),
        ("Cross-Origin-Resource-Policy", "same-origin")
      ]
