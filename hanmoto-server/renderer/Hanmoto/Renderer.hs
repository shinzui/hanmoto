module Hanmoto.Renderer (RendererSettings (..), RenderFailure (..), mkRenderer, renderRevision, selfTest, checkRecovery) where

import Control.Concurrent (threadDelay)
import Control.Concurrent.STM
import Control.Exception (bracket)
import Data.Aeson (FromJSON (..), eitherDecodeStrict', encode, object, withObject, (.:), (.=))
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (atomicModifyIORef', newIORef, readIORef)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Word (Word64)
import Hanmoto.Gateway.Content (contentHeaders)
import Hanmoto.Publication.Identity (PublicationId, RevisionId, parseRevisionId)
import Hanmoto.Publication.Storage hiding (withObject)
import Hanmoto.Publication.Thumbnail
import Hanmoto.Renderer.Chromium
import Hanmoto.Renderer.Content (AssetResponse (..))
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types
import Network.Wai
import Network.Wai.Handler.Warp qualified as Warp

data RendererSettings = RendererSettings
  { reader :: !ObjectReader,
    token :: !RendererToken,
    driver :: !Driver,
    concurrency :: !Int,
    maxManifestBytes :: !Word64
  }

data RenderRequest = RenderRequest !Text !Text

instance FromJSON RenderRequest where
  parseJSON = withObject "render request" $ \value ->
    RenderRequest <$> value .: "publication" <*> value .: "revision"

mkRenderer :: RendererSettings -> IO Bool -> IO Application
mkRenderer settings isReady = do
  slots <- newTVarIO settings.concurrency
  let takeSlot = atomically $ do
        free <- readTVar slots
        if free > 0 then writeTVar slots (free - 1) >> pure True else pure False
      releaseSlot held = if held then atomically (modifyTVar' slots (+ 1)) else pure ()
  pure $ \request respond -> case (requestMethod request, pathInfo request) of
    ("GET", ["health", "live"]) -> respond (responseLBS status200 [] "")
    ("GET", ["health", "ready"]) -> do
      ready <- isReady
      respond $ if ready then responseLBS status200 [] "" else unavailable
    ("POST", ["render"])
      | not (maybe False (verifyRendererAuthorization settings.token) (lookup hAuthorization (requestHeaders request))) ->
          respond (problem status401 "unauthorized" [])
      | otherwise -> do
          ready <- isReady
          if not ready
            then respond unavailable
            else do
              body <- readRequest request 0 []
              case body of
                Nothing -> respond (problem status413 "request_too_large" [])
                Just bytes -> case eitherDecodeStrict' bytes of
                  Right (RenderRequest pub rev)
                    | Right publication <- KindID.parseText pub,
                      Right revision <- parseRevisionId rev -> do
                        outcome <- bracket takeSlot releaseSlot $ \held ->
                          if held then renderRevision settings publication revision else pure (Left RendererUnavailable)
                        respond (either renderProblem picture outcome)
                  _ -> respond (problem status400 "invalid_request" [])
    _ -> respond (problem status404 "not_found" [])
  where
    readRequest request count chunks = do
      chunk <- getRequestBodyChunk request
      let total = count + Bytes.length chunk
      if total > 4096
        then pure Nothing
        else
          if Bytes.null chunk
            then pure (Just (Bytes.concat (reverse chunks)))
            else readRequest request total (chunk : chunks)
    picture bytes = responseLBS status200 [(hContentType, "image/webp"), (hCacheControl, "no-store")] (Lazy.fromStrict bytes)
    unavailable = renderProblem RendererUnavailable
    renderProblem = \case
      RevisionUnavailable -> problem status404 "revision_unavailable" []
      StorageUnavailable -> problem status503 "storage_unavailable" []
      RendererUnavailable -> problem status503 "renderer_unavailable" []
      RenderFailed reason -> problem status422 "render_failed" ["detail" .= reason]
    problem status code details =
      responseLBS status [(hContentType, "application/json"), (hCacheControl, "no-store")] (encode (object (("code" .= (code :: Text)) : details)))

renderRevision :: RendererSettings -> PublicationId -> RevisionId -> IO (Either RenderFailure Bytes.ByteString)
renderRevision settings publication revision = do
  manifest <- readManifest settings.reader settings.maxManifestBytes publication revision
  case manifest of
    Left (MissingObject _) -> pure (Left RevisionUnavailable)
    Left (InvalidStoredObject _) -> pure (Left (RenderFailed "entry"))
    Left _ -> pure (Left StorageUnavailable)
    Right (_, document) -> capture settings.driver settings.reader document

selfTest :: Driver -> IO (Either RenderFailure Text)
selfTest driver = do
  hits <- newIORef (0 :: Int)
  Warp.testWithApplication
    (pure $ \_ respond -> atomicModifyIORef' hits (\count -> (count + 1, ())) >> respond (responseLBS status200 [] ""))
    $ \port -> do
      manager <- Http.newManager Http.defaultManagerSettings
      control <- Http.parseRequest ("http://127.0.0.1:" <> show port)
      _ <- Http.httpNoBody control manager
      result <- captureWithAssets driver (Just port) "https://render.invalid/~g/render/self-test.html" () fixture
      observed <- readIORef hits
      pure (if observed == 1 then fmap snd result else Left (RenderFailed "exit"))
  where
    fixture () _ path =
      pure $ Right $ ((),) $ case path of
        "/~g/render/self-test.html" ->
          asset
            "text/html; charset=utf-8"
            "same-site"
            "<!doctype html><link rel=stylesheet href=self-test.css><body>Hanmoto thumbnail self-test<img src=self-test.svg><div id=below></div><script>setTimeout(() => { document.body.style.background = 'lime' }, 2000)</script>"
        "/~g/render/self-test.css" ->
          asset "text/css" "cross-origin" "body{margin:0;background:red}@media(min-width:1200px){body{border-top:100px solid blue}}img{position:absolute;top:220px;left:20px;width:80px;height:80px}#below{position:absolute;top:900px;width:100vw;height:800px;background:magenta}"
        "/~g/render/self-test.svg" ->
          asset
            "image/svg+xml"
            "cross-origin"
            "<svg xmlns='http://www.w3.org/2000/svg' width='80' height='80'><rect width='80' height='80' fill='yellow'/></svg>"
        _ -> AssetResponse 404 [] ""
    asset media policy bytes =
      AssetResponse
        200
        ( [("Content-Type", media), ("Access-Control-Allow-Origin", "null")]
            <> contentHeaders ["'none'"] (Just "https://render.invalid") "no-store" policy
        )
        bytes

-- Drive the parent's independent timeout while a browser is waiting for an asset.
-- A normal fixture exercises the same runtime again after the launcher is reaped.
checkRecovery :: Driver -> IO (Either RenderFailure Text)
checkRecovery driver = do
  result <- captureWithAssets driver Nothing "https://render.invalid/~g/render/blocked.html" () $ \() _ path ->
    if path == "/~g/render/blocked.html"
      then pure $ Right ((), AssetResponse 200 [("Content-Type", "text/html")] "<img src=wait.svg>")
      else do
        threadDelay 30_000_000
        pure (Left (RenderFailed "entry"))
  case result of
    Left (RenderFailed "timeout") -> selfTest driver
    Left failure -> pure (Left failure)
    Right _ -> pure (Left (RenderFailed "entry"))
