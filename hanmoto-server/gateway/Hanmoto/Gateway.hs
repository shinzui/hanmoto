module Hanmoto.Gateway
  ( ArtifactView (..),
    GatewaySettings (..),
    ShellOrigin,
    shellOrigin,
    mkGateway,
    mkGatewayWithObserver,
  )
where

import Control.Concurrent.MVar (modifyMVar_, newMVar, readMVar)
import Control.Exception (SomeAsyncException, SomeException, fromException, tryJust)
import Control.Monad (unless, void, when)
import Data.Aeson (encode)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Builder (byteString)
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (find, minimumBy)
import Data.Map.Strict qualified as Map
import Data.Ord (comparing)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8', encodeUtf8)
import Data.Time (UTCTime, addUTCTime, diffUTCTime)
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import Hanmoto.Gateway.Selection (selectionBridge)
import Hanmoto.Publication.Grant
import Hanmoto.Publication.Identity (PublicationId, RevisionId)
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Storage
import Network.HTTP.Types (ResponseHeaders, Status, hContentLength, hContentType, hLocation, methodGet, methodHead, status200, status303, status403, status404, status405, status410, status503, urlEncode)
import Network.URI (URI (..), URIAuth (..), parseURI)
import Network.Wai (Application, Request, Response, ResponseReceived, pathInfo, requestHeaderHost, requestMethod, responseLBS, responseStream)

newtype ShellOrigin = ShellOrigin Text

shellOrigin :: Text -> Maybe ShellOrigin
shellOrigin input = do
  parsed <- parseURI (Text.unpack input)
  authority <- parsed.uriAuthority
  _ <- contentDomain (Text.pack (authority.uriRegName <> authority.uriPort))
  if parsed.uriScheme == "https:"
    && null authority.uriUserInfo
    && not (null authority.uriRegName)
    && all null [parsed.uriPath, parsed.uriQuery, parsed.uriFragment]
    then pure (ShellOrigin input)
    else Nothing

data GatewaySettings = GatewaySettings
  { domain :: !ContentDomain,
    -- Read per request, so a rotated key set takes effect without a restart.
    verifiers :: !(IO GrantVerifiers),
    reader :: !ObjectReader,
    shells :: ![ShellOrigin],
    clock :: !(IO UTCTime),
    cacheSeconds :: !Int,
    cacheEntries :: !Int,
    maxManifestBytes :: !Word64
  }

data CachedManifest = CachedManifest
  { validUntil :: !UTCTime,
    manifest :: !Manifest
  }

data ArtifactView = ArtifactView
  { publicationId :: !PublicationId,
    revisionId :: !RevisionId,
    completedAt :: !UTCTime,
    startedTick :: !Word64
  }
  deriving stock (Eq, Show)

mkGateway :: GatewaySettings -> IO Application
mkGateway = buildGateway Nothing

-- The observer runs on the response thread and must return promptly.
mkGatewayWithObserver :: GatewaySettings -> (ArtifactView -> IO ()) -> IO Application
mkGatewayWithObserver settings observer = buildGateway (Just observer) settings

buildGateway :: Maybe (ArtifactView -> IO ()) -> GatewaySettings -> IO Application
buildGateway observer settings = do
  unless (settings.cacheSeconds >= 0 && settings.cacheSeconds <= 30 && settings.cacheEntries > 0 && settings.maxManifestBytes > 0 && not (null settings.shells)) $
    fail "Invalid gateway cache or shell configuration"
  cache <- newMVar Map.empty
  pure $ \request respond -> do
    now <- settings.clock
    verifiers <- settings.verifiers
    let method = requestMethod request
        reply origin code detail = respond (failure settings origin method code detail)
        checked token = do
          host <- maybe (Left InvalidGrant) Right (requestHeaderHost request)
          name <- either (const (Left InvalidGrant)) Right (decodeUtf8' host)
          verifyGrant verifiers settings.domain now name token
    if method /= methodGet && method /= methodHead
      then reply Nothing status405 "Use GET or HEAD to read a revision."
      else case pathInfo request of
        "~g" : token : segments -> case checked token of
          Left ExpiredGrant -> respond (expired settings method)
          Left _ -> reply Nothing status403 "This viewer link is unavailable."
          Right claims -> do
            let key = (claims.publication, claims.revision)
                origin = Just claims.origin
            cached <- findManifest now cache key
            case cached of
              Left (MissingObject _) -> reply origin status404 "This revision is unavailable."
              Left _ -> reply origin status503 "The revision store is unavailable."
              Right entry
                | null segments || segments == [""] ->
                    respond (entryRedirect settings claims token entry.manifest)
                | otherwise ->
                    case requestedFile entry.manifest segments of
                      Nothing -> reply origin status404 "This path is unavailable."
                      Just file -> serveFile settings observer request respond claims entry file
        _ -> reply Nothing status404 "This path is unavailable."
  where
    findManifest now cache key@(publication, revision) = do
      entries <- readMVar cache
      case Map.lookup key entries of
        Just entry | now < entry.validUntil -> pure (Right entry)
        _ -> do
          loaded <- readManifest settings.reader settings.maxManifestBytes publication revision
          pureResult <- case loaded of
            Left unavailable -> pure (Left unavailable)
            Right (_, manifest) -> do
              let entry = CachedManifest (addUTCTime (fromIntegral settings.cacheSeconds) now) manifest
              if settings.cacheSeconds > 0
                then modifyMVar_ cache $ \current -> do
                  let usable = Map.filter ((now <) . (.validUntil)) current
                      inserted = Map.insert key entry usable
                      trimmed
                        | Map.size inserted > settings.cacheEntries =
                            Map.delete (fst (minimumBy (comparing ((.validUntil) . snd)) (Map.toList inserted))) inserted
                        | otherwise = inserted
                  pure trimmed
                else pure ()
              pure (Right entry)
          pure pureResult

requestedFile :: Manifest -> [Text] -> Maybe ManifestFile
requestedFile manifest segments = do
  unless (all (\segment -> not (Text.null segment || Text.any (\c -> c == '/' || c == '\\') segment)) segments) Nothing
  wanted <- relativePath (Text.intercalate "/" segments)
  find ((== wanted) . (.path)) (manifestFiles manifest)

entryRedirect :: GatewaySettings -> GrantClaims -> Text -> Manifest -> Response
entryRedirect settings claims token manifest =
  let escape = urlEncode False . encodeUtf8
      destination = "/~g/" <> encodeUtf8 token <> "/" <> Bytes.intercalate "/" (map escape (Text.splitOn "/" (pathText (entryPath manifest))))
   in responseLBS status303 ((hLocation, destination) : headers settings (Just claims.origin) "private, no-store" "same-site") ""

serveFile :: GatewaySettings -> Maybe (ArtifactView -> IO ()) -> Request -> (Response -> IO ResponseReceived) -> GrantClaims -> CachedManifest -> ManifestFile -> IO ResponseReceived
serveFile settings observer request respond claims cached file = do
  started <- newIORef False
  let sendResponse response = writeIORef started True >> respond response
  outcome <- readBlob settings.reader file.sha256Digest $ \info pull -> do
    if info.bytes /= sizeBytes file.size
      then sendResponse unavailable
      else do
        now <- settings.clock
        let expiry = grantExpiry claims
            freshness = max 0 (floor (diffUTCTime (min expiry cached.validUntil) now) :: Int)
            media = mediaTypeText file.media
            isEntry = media == "text/html" && file.path == entryPath cached.manifest
            appendix = if isEntry then bridgeScript settings else ""
            contentType = if isEntry then "text/html; charset=utf-8" else encodeUtf8 media
            policy = "private, immutable, must-revalidate, max-age=" <> encodeUtf8 (Text.pack (show freshness))
            asset = embeddableAsset media
            responseHeaders =
              [ (hContentType, contentType),
                (hContentLength, encodeUtf8 (Text.pack (show (toInteger info.bytes + toInteger (Bytes.length appendix)))))
              ]
                <> [("Access-Control-Allow-Origin", "null") | asset || media == "application/json"]
                <> headers settings (Just claims.origin) policy (if asset then "cross-origin" else "same-site")
        if requestMethod request == methodHead
          then sendResponse (responseLBS status200 responseHeaders "")
          else sendResponse $ responseStream status200 responseHeaders $ \send flush -> do
            observation <- traverse (\observe -> (observe,) <$> getMonotonicTimeNSec) (if isEntry then observer else Nothing)
            let stream !remaining = do
                  chunk <- pull
                  if Bytes.null chunk
                    then do
                      unless (Bytes.null appendix) (send (byteString appendix))
                      when (remaining == Just 0) $ do
                        flush
                        forObserver observation
                    else send (byteString chunk) >> stream (subtractChunk remaining chunk)
                subtractChunk remaining chunk = do
                  bytes <- remaining
                  let sent = fromIntegral (Bytes.length chunk)
                  if sent <= bytes then Just (bytes - sent) else Nothing
            stream (info.bytes <$ observation)
  case outcome of
    Left _ -> do
      sent <- readIORef started
      if sent then ioError (userError "Revision stream interrupted") else respond unavailable
    Right response -> pure response
  where
    unavailable = failure settings (Just claims.origin) (requestMethod request) status503 "The revision bytes are unavailable."
    forObserver = maybe (pure ()) $ \(observe, tick) ->
      void $ tryJust synchronous $ do
        completedAt <- settings.clock
        observe (ArtifactView claims.publication claims.revision completedAt tick)
    synchronous :: SomeException -> Maybe SomeException
    synchronous exception = case fromException @SomeAsyncException exception of
      Just _ -> Nothing
      Nothing -> Just exception

failure :: GatewaySettings -> Maybe Text -> ByteString -> Status -> Lazy.ByteString -> Response
failure settings origin method status detail =
  responseLBS status ((hContentType, "text/plain; charset=utf-8") : methodHeaders <> headers settings origin "private, no-store" "same-site") $
    if method == methodHead then "" else detail
  where
    methodHeaders = [("Allow", "GET, HEAD") | status == status405]

expired :: GatewaySettings -> ByteString -> Response
expired settings method =
  responseLBS status410 ((hContentType, "text/html; charset=utf-8") : headers settings Nothing "private, no-store" "same-site") $
    if method == methodHead
      then ""
      else
        "<!doctype html><html lang=en><meta charset=utf-8><title>Viewer link expired</title>"
          <> "<p>This viewer link expired. Return to the viewer to refresh it.</p>"
          <> "<script>if (parent !== window) for (const origin of "
          <> encode [site | ShellOrigin site <- settings.shells]
          <> ") parent.postMessage({type:'hanmoto.grant.expired.v1'}, origin);</script>"

-- Opaque sandbox origins cannot load no-CORS assets under same-site CORP.
-- Only manifest-declared, grant-checked asset representations need the exception.
embeddableAsset :: Text -> Bool
embeddableAsset media =
  media `elem` ["text/css", "text/javascript", "application/javascript"]
    || any (`Text.isPrefixOf` media) ["font/", "image/", "audio/", "video/"]

headers :: GatewaySettings -> Maybe Text -> ByteString -> ByteString -> ResponseHeaders
headers settings origin caching resourcePolicy =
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
    frameAncestors = Bytes.intercalate " " [encodeUtf8 site | ShellOrigin site <- settings.shells]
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

bridgeScript :: GatewaySettings -> ByteString
bridgeScript settings =
  "<script>(() => { const allowedShells = "
    <> Lazy.toStrict (encode [site | ShellOrigin site <- settings.shells])
    <> ";\n"
    <> selectionBridge
    <> "\n})();</script>"
