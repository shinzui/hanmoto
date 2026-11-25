module Hanmoto.Server.GuestShell (guestShell) where

import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as Ascii
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (toLower)
import Data.IORef (atomicModifyIORef', newIORef)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import GHC.Clock (getMonotonicTimeNSec)
import Hanmoto.Api.Result (Outcome (..))
import Hanmoto.Server.Management (GuestView (..), Management, ShareConfig (..), redeemShare)
import Network.HTTP.Types
import Network.Socket (SockAddr (..))
import Network.Wai

guestShell :: Management -> ShareConfig -> IO Middleware
guestShell management config = do
  windows <- newIORef (0, Map.empty)
  pure $ \application request respond ->
    let onShareHost = fmap (Ascii.map toLower) (requestHeaderHost request) == Just (Ascii.map toLower config.host)
     in case pathInfo request of
          ["s", raw] | onShareHost -> do
            let method = requestMethod request
            if method /= methodGet && method /= methodHead
              then respond (responseLBS status405 (("Allow", "GET, HEAD") : headers "'none'") "")
              else do
                minute <- (`div` 60_000_000_000) <$> getMonotonicTimeNSec
                allowed <- atomicModifyIORef' windows $ \(prior, counts) ->
                  let active = if prior == minute then counts else Map.empty
                      client = withoutPort (remoteHost request)
                   in case Map.lookup client active of
                        Just count | count >= (60 :: Int) -> ((minute, active), False)
                        Nothing | Map.size active >= 8_192 -> ((minute, active), False)
                        _ -> ((minute, Map.insertWith (+) client 1 active), True)
                let send status extra csp media body =
                      respond (responseLBS status (extra <> ((hContentType, media) : headers csp)) (if method == methodHead then "" else body))
                    missing = send status404 [] "'none'" "text/plain; charset=utf-8" "This share link is unavailable."
                if not allowed
                  then send status429 [("Retry-After", "60")] "'none'" "text/plain; charset=utf-8" "Too many share requests."
                  else
                    if Text.length raw /= 43
                      then missing
                      else
                        redeemShare management raw >>= \case
                          Success guest ->
                            send status200 [] (encodeUtf8 guest.contentOrigin) "text/html; charset=utf-8" (render guest)
                          Unavailable _ ->
                            send status503 [] "'none'" "text/plain; charset=utf-8" "Sharing is temporarily unavailable."
                          _ -> missing
          "s" : _ -> respond (responseLBS status404 (headers "'none'") "")
          _ | onShareHost -> respond (responseLBS status404 (headers "'none'") "")
          _ -> application request respond

withoutPort :: SockAddr -> SockAddr
withoutPort = \case
  SockAddrInet _ address -> SockAddrInet 0 address
  SockAddrInet6 _ _ address scope -> SockAddrInet6 0 0 address scope
  other -> other

headers :: ByteString -> ResponseHeaders
headers frameSource =
  [ (hCacheControl, "private, no-store"),
    ("Referrer-Policy", "no-referrer"),
    ("X-Content-Type-Options", "nosniff"),
    ("Cross-Origin-Opener-Policy", "same-origin"),
    ("Cross-Origin-Resource-Policy", "same-origin"),
    ("Content-Security-Policy", "default-src 'none'; frame-src " <> frameSource <> "; base-uri 'none'; frame-ancestors 'none'; form-action 'none'")
  ]

render :: GuestView -> Lazy.ByteString
render guest =
  Lazy.fromStrict . encodeUtf8 $
    "<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content=\"width=device-width, initial-scale=1\"><title>"
      <> title
      <> "</title><h1>"
      <> title
      <> "</h1><p>Revision "
      <> number guest.sequence
      <> "</p><p>Revocation blocks new visits immediately. Existing viewer links can work for up to "
      <> number guest.lifetime
      <> " seconds. Reload to request access again.</p>"
      <> "<p><a rel=\"noreferrer noopener\" target=_blank href=\""
      <> content
      <> "\">Open full screen</a></p>"
      <> "<iframe title=\"Shared publication\" sandbox=\"allow-scripts\" referrerpolicy=\"no-referrer\" width=\"100%\" height=\"720\" src=\""
      <> content
      <> "\"></iframe></html>"
  where
    title = escape guest.title
    content = escape guest.contentUrl
    number :: (Show a) => a -> Text
    number = Text.pack . show
    escape = Text.concatMap $ \case
      '<' -> "&lt;"
      '>' -> "&gt;"
      '&' -> "&amp;"
      '"' -> "&quot;"
      c -> Text.singleton c
