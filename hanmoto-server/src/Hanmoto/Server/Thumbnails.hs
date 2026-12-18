{-# LANGUAGE RankNTypes #-}

module Hanmoto.Server.Thumbnails (ThumbnailWorker (..), renderPending, runThumbnailWorker, runThumbnailCleanup) where

import Control.Concurrent (threadDelay)
import Control.Exception (try)
import Control.Monad (forever, void)
import Data.Aeson (Value (..), decodeStrict', encode, object, (.=))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Char8 qualified as Char8
import Data.ByteString.Lazy qualified as Lazy
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text.IO qualified as Text
import Effectful (Eff)
import Hanmoto.Publication.Identity (revisionIdText)
import Hanmoto.Publication.Storage (readBounded, thumbnailKey)
import Hanmoto.Publication.Storage.Publish
import Hanmoto.Publication.Thumbnail
import Hanmoto.Server.Management (DatabaseEffects)
import Kiroku.Store.Error (StoreError)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types
import System.IO (stderr)
import System.Timeout (timeout)

data ThumbnailWorker = ThumbnailWorker
  { publisher :: !Publisher,
    database :: forall a. Eff DatabaseEffects a -> IO (Either StoreError a),
    manager :: !Http.Manager,
    renderer :: !Http.Request,
    token :: !RendererToken
  }

data CaptureResult = Captured !ByteString | Rejected !Text | Retry

runThumbnailWorker :: ThumbnailWorker -> IO ()
runThumbnailWorker worker = forever $ do
  void (renderPending worker)
  threadDelay 5_000_000

runThumbnailCleanup ::
  Publisher -> (forall a. Eff DatabaseEffects a -> IO (Either StoreError a)) -> IO ()
runThumbnailCleanup publisher database = forever $ do
  result <- database (cleanThumbnails publisher Nothing)
  case result of
    Right (Right _) -> pure ()
    _ -> Text.hPutStrLn stderr "Thumbnail cleanup is pending"
  threadDelay 60_000_000

renderPending :: ThumbnailWorker -> IO Int
renderPending worker@ThumbnailWorker {database} = go 0
  where
    go count | count >= 4 = pure count
    go count = do
      nonce <- KindID.toText <$> KindID.genKindID @"claim"
      result <- database (claimThumbnail worker.publisher nonce)
      case result of
        Right (Right (Just claim)) -> handle claim >> go (count + 1)
        Right (Right Nothing) -> pure count
        _ -> count <$ Text.hPutStrLn stderr "Could not claim a thumbnail"
    handle claim = do
      result <- try @Http.HttpException (timeout 60_000_000 (sendRender worker claim))
      case result of
        Right (Just (Captured bytes)) -> do
          outcome <- database (storeThumbnail worker.publisher claim bytes)
          case outcome of
            Right (Right _) -> pure ()
            _ -> retry claim
        Right (Just (Rejected reason)) -> do
          Text.hPutStrLn stderr ("Thumbnail capture failed: " <> reason)
          _ <- database (failThumbnail claim reason)
          pure ()
        _ -> retry claim
    retry claim = do
      Text.hPutStrLn stderr "Thumbnail attempt deferred"
      _ <- database (returnThumbnail claim)
      pure ()

sendRender :: ThumbnailWorker -> ThumbnailClaim -> IO CaptureResult
sendRender worker claim = Http.withResponse request worker.manager $ \response ->
  case Http.responseStatus response of
    status | status == status200 ->
      case lookup hContentType (Http.responseHeaders response) of
        Just value | Char8.map lower (Char8.takeWhile (/= ';') value) == "image/webp" -> do
          body <- readBounded key maxThumbnailBytes (Http.responseBody response)
          pure $ case Lazy.toStrict <$> body of
            Left _ -> Rejected "too_large"
            Right bytes | validThumbnail bytes -> Captured bytes
            -- An older renderer can still answer while a new version rolls out.
            Right bytes | validLegacyThumbnail bytes -> Retry
            _ -> Rejected "dimensions"
        _ -> pure (Rejected "invalid_response")
    status | status == status404 -> pure (Rejected "revision_unavailable")
    status | statusCode status == 422 -> do
      body <- readBounded key 4096 (Http.responseBody response)
      pure (Rejected (either (const "render_failed") (failureReason . Lazy.toStrict) body))
    _ -> pure Retry
  where
    key = thumbnailKey claim.publication claim.revision
    lower c | c >= 'A' && c <= 'Z' = toEnum (fromEnum c + 32)
    lower c = c
    request =
      worker.renderer
        { Http.method = methodPost,
          Http.path = "/render",
          Http.requestHeaders = [(hAuthorization, rendererAuthorization worker.token), (hContentType, "application/json")],
          Http.requestBody =
            Http.RequestBodyLBS
              ( encode
                  ( object
                      ["publication" .= KindID.toText claim.publication, "revision" .= revisionIdText claim.revision]
                  )
              ),
          Http.redirectCount = 0,
          Http.checkResponse = \_ _ -> pure (),
          Http.responseTimeout = Http.responseTimeoutMicro 60_000_000
        }

failureReason :: Bytes.ByteString -> Text
failureReason bytes =
  case decodeStrict' bytes of
    Just (Object fields)
      | Just (String reason) <- KeyMap.lookup "detail" fields,
        reason `elem` ["timeout", "navigation", "entry", "exit", "limit", "too_large", "dimensions"] ->
          reason
    _ -> "render_failed"
