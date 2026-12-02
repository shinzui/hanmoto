{-# LANGUAGE TemplateHaskell #-}

module Hanmoto.Server.MemberUi (serveMemberUi) where

import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as Lazy
import Data.FileEmbed (embedFile, makeRelativeToProject)
import Data.KindID qualified as KindID
import Hanmoto.Server.Chrome (serveFont, themeStyle)
import Network.HTTP.Types
import Network.Wai

serveMemberUi :: Middleware -> Middleware
serveMemberUi authenticate application request respond =
  case pathInfo request of
    [] -> page
    ["manage", "new"] -> page
    ["manage", "publications", publication]
      | Right _ <- KindID.parseText @"pub" publication -> page
    ["viewer", "member.js"] -> asset memberScript
    ["viewer", "member-api.js"] -> asset memberApi
    ["viewer", "member-publish.js"] -> asset memberPublish
    ["viewer", "member-share.js"] -> asset memberShare
    ["viewer", "member.css"] -> serve "text/css; charset=utf-8" memberStyle request respond
    ["viewer", "theme.css"] -> serve "text/css; charset=utf-8" themeStyle request respond
    ["viewer", "paper-mono.woff2"] -> serveFont request respond
    _ -> application request respond
  where
    page = authenticate (serve "text/html; charset=utf-8" memberHtml) request respond
    asset script = serve "text/javascript; charset=utf-8" script request respond

serve :: ByteString -> ByteString -> Application
serve contentType bytes request respond
  | requestMethod request == methodGet = send status200 [] (Lazy.fromStrict bytes)
  | requestMethod request == methodHead = send status200 [] ""
  | otherwise = send status405 [("Allow", "GET, HEAD")] ""
  where
    send status extra body = respond (responseLBS status (extra <> headers) body)
    headers =
      [ (hContentType, contentType),
        (hCacheControl, "private, no-store"),
        ("Referrer-Policy", "no-referrer"),
        ("X-Content-Type-Options", "nosniff"),
        ("Cross-Origin-Opener-Policy", "same-origin"),
        ("Cross-Origin-Resource-Policy", "same-origin"),
        ("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
      ]

memberHtml, memberScript, memberApi, memberPublish, memberShare, memberStyle :: ByteString
memberHtml = $(makeRelativeToProject "viewer/member.html" >>= embedFile)
memberScript = $(makeRelativeToProject "viewer/member.js" >>= embedFile)
memberApi = $(makeRelativeToProject "viewer/member-api.js" >>= embedFile)
memberPublish = $(makeRelativeToProject "viewer/member-publish.js" >>= embedFile)
memberShare = $(makeRelativeToProject "viewer/member-share.js" >>= embedFile)
memberStyle = $(makeRelativeToProject "viewer/member.css" >>= embedFile)
