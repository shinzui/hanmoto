module Main (main) where

import Control.Concurrent.Async (wait, withAsync)
import Control.Concurrent.MVar (newEmptyMVar, putMVar, takeMVar)
import Data.Aeson (encode, object, (.=))
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Char8 qualified as Char8
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (atomicModifyIORef', newIORef, readIORef)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Publication.Identity
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Storage
import Hanmoto.Publication.Storage.Filesystem
import Hanmoto.Publication.Thumbnail
import Hanmoto.Renderer
import Hanmoto.Renderer.Chromium
import Hanmoto.Renderer.Content
import Network.HTTP.Types
import Network.Wai (Application, Request (..), responseLBS)
import Network.Wai.Handler.Warp qualified as Warp
import Network.Wai.Test
import System.Directory (findExecutable, getCurrentDirectory)
import System.Environment (getArgs, getEnv, lookupEnv)
import System.FilePath (takeDirectory, (</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Info (os)
import Test.Tasty
import Test.Tasty.HUnit
import Text.Read (readMaybe)

main :: IO ()
main = do
  args <- getArgs
  runtime <- traverse driverSettings =<< lookupEnv "HANMOTO_PLAYWRIGHT_MODULE"
  if args == ["--serve-fixtures"]
    then do
      driver <- require runtime
      token <- require . rendererToken . Text.pack =<< getEnv "HANMOTO_RENDERER_TOKEN"
      path <- getEnv "HANMOTO_RENDERER_FS_ROOT"
      port <- require . readMaybe =<< getEnv "HANMOTO_RENDERER_PORT"
      _ <- selfTest driver >>= right
      mkRenderer (settings driver token (filesystemReader path)) (pure True) >>= Warp.run port
    else
      defaultMain $
        testGroup "thumbnail renderer" $
          [ testCase "authentication, input bounds, missing manifest and readiness" httpChecks,
            testCase "path decoding, shared content headers and short reads" contentChecks,
            testCase "malformed WebP fails validation" (assertBool "malformed image rejected" (not (validThumbnail "RIFF0000WEBP"))),
            testCase "busy slot releases after the render request" busyChecks
          ]
            <> concat
              [ [ testCase "driver rejects oversized and malformed frames" (protocolChecks driver),
                  testCase "captures local fonts with distinct metrics and blocks external requests" (fontChecks driver),
                  testCase "browser captures fixture and architecture and rejects navigation, timeout and broken entry" (browserChecks driver)
                ]
              | driver <- maybe [] pure runtime
              ]
  where
    driverSettings modulePath = do
      node <- (lookupEnv "HANMOTO_RENDERER_NODE" >>= maybe (findExecutable "node") (pure . Just)) >>= require
      script <- getEnv "HANMOTO_CAPTURE_SCRIPT"
      chrome <- lookupEnv "HANMOTO_RENDERER_CHROMIUM"
      launch <-
        if os == "linux"
          then Isolated <$> ((lookupEnv "HANMOTO_RENDERER_UNSHARE" >>= maybe (findExecutable "unshare") (pure . Just)) >>= require)
          else pure FixtureDriver
      pure (Driver node script modulePath chrome launch)

settings :: Driver -> RendererToken -> ObjectReader -> RendererSettings
settings driver token reader = RendererSettings reader token driver 1 1_000_000

testToken :: IO RendererToken
testToken = require (rendererToken "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")

unusedDriver :: Driver
unusedDriver = Driver "/absent" "/absent" "/absent" Nothing FixtureDriver

httpChecks :: IO ()
httpChecks = withSystemTempDirectory "hanmoto-renderer-http" $ \root -> do
  token <- testToken
  pub <- KindID.genKindID @"pub"
  rev <- newRevisionId
  application <- mkRenderer (settings unusedDriver token (filesystemReader root)) (pure True)
  render application "Bearer wrong" pub rev >>= ((@?= status401) . simpleStatus)
  render application (rendererAuthorization token) pub rev >>= ((@?= status404) . simpleStatus)
  call application [(hAuthorization, rendererAuthorization token)] "{" >>= ((@?= status400) . simpleStatus)
  call application [(hAuthorization, rendererAuthorization token)] (Lazy.replicate 4097 32) >>= ((@?= status413) . simpleStatus)
  pending <- mkRenderer (settings unusedDriver token (filesystemReader root)) (pure False)
  runSession (request (setPath defaultRequest "/health/ready")) pending >>= ((@?= status503) . simpleStatus)
  runSession (request (setPath defaultRequest "/health/live")) pending >>= ((@?= status200) . simpleStatus)

busyChecks :: IO ()
busyChecks = do
  token <- testToken
  entered <- newEmptyMVar
  release <- newEmptyMVar
  pub <- KindID.genKindID @"pub"
  rev <- newRevisionId
  let reader =
        ObjectReader
          { inspectObject = pure . Left . MissingObject,
            openObject = \key _ _ -> putMVar entered () >> takeMVar release >> pure (Left (MissingObject key))
          }
  application <- mkRenderer (settings unusedDriver token reader) (pure True)
  let invoke = render application (rendererAuthorization token) pub rev
  withAsync invoke $ \active -> do
    takeMVar entered
    invoke >>= ((@?= status503) . simpleStatus)
    putMVar release ()
    wait active >>= ((@?= status404) . simpleStatus)

contentChecks :: IO ()
contentChecks = do
  (document, file) <- fixture [("guide/index %.html", "text/html", "<h1>Fixture</h1>")]
  entryUrl document @?= "https://render.invalid/~g/render/guide/index%20%25.html"
  resolveAsset document "/~g/render/guide/index%20%25.html" @?= Just file
  mapM_
    (\path -> resolveAsset document path @?= Nothing)
    ["/guide/index%20%25.html", "/~g/render/guide%2findex%20%25.html", "/~g/render/guide/index%20%.html", "/~g/render/guide/%ff"]
  let AssetResponse status headers _ = assetResponse document file ""
  status @?= 200
  lookup hContentType headers @?= Just "text/html; charset=utf-8"
  lookup "Cross-Origin-Resource-Policy" headers @?= Just "same-site"
  let broken = ObjectReader {inspectObject = pure . Left . MissingObject, openObject = \_ _ body -> Right <$> body (ObjectInfo (Generation "g") (sizeBytes file.size)) (pure "")}
  readAsset broken file >>= (@?= Left (SizeMismatch file.path))

protocolChecks :: Driver -> IO ()
protocolChecks driver = withSystemTempDirectory "hanmoto-renderer-protocol" $ \root -> do
  let script = root </> "mock.mjs"
      check program expected = do
        Bytes.writeFile script ("import { readSync } from 'node:fs'; readSync(0, Buffer.alloc(65536)); " <> program)
        answer <- captureWithAssets driver {script, launcher = FixtureDriver} Nothing entry () $ \() _ _ ->
          pure (Left (RenderFailed "entry"))
        answer @?= Left (RenderFailed expected)
  check "console.log(JSON.stringify({kind:'image',length:262145,version:'test'}))" "too_large"
  check "console.log(JSON.stringify({kind:'image',length:100,version:'test'})); process.stdout.write('truncated')" "dimensions"
  check "console.log('x'.repeat(65537))" "exit"
  where
    entry = "https://render.invalid/~g/render/index.html"

fontChecks :: Driver -> IO ()
fontChecks driver = do
  font <- Bytes.readFile "test/fixture.woff2"
  hits <- newIORef (0 :: Int)
  Warp.testWithApplication
    (pure $ \_ respond -> atomicModifyIORef' hits (\count -> (count + 1, ())) >> respond (responseLBS status200 [] ""))
    $ \port -> do
      let remote = "http://127.0.0.1:" <> Char8.pack (show port) <> "/outside"
          header media = [("Content-Type", media), ("Access-Control-Allow-Origin", "null")]
          entry = "https://render.invalid/~g/render/font.html"
          check enabled = captureWithAssets driver (Just port) entry () $ \() _ path ->
            pure $ Right $ ((),) $ case path of
              "/~g/render/font.html" ->
                AssetResponse 200 (header "text/html") $
                  "<!doctype html><link rel=stylesheet href=fixture.css><img src=fixture.svg><img hidden src='"
                    <> remote
                    <> "'><script>fetch('"
                    <> remote
                    <> "').catch(() => {});"
                    <> (if enabled then fontMarker else "")
                    <> "</script>"
              "/~g/render/fixture.css" ->
                AssetResponse
                  200
                  (header "text/css")
                  "@font-face{font-family:Fixture;src:url(fixture.woff2)}body{margin:0;background:red;border-top:100px solid blue}img{position:absolute;top:220px;left:20px;width:80px;height:80px}"
              "/~g/render/fixture.woff2" -> AssetResponse 200 (header "font/woff2") font
              "/~g/render/fixture.svg" ->
                AssetResponse 200 (header "image/svg+xml") "<svg xmlns='http://www.w3.org/2000/svg' width='80' height='80'><rect width='80' height='80' fill='yellow'/></svg>"
              _ -> AssetResponse 404 [] ""
      _ <- check True >>= right
      check False >>= (@?= Left (RenderFailed "entry"))
      readIORef hits >>= (@?= 0)
  where
    fontMarker =
      "document.fonts.load('48px Fixture', 'H').then(faces => {"
        <> "const ctx = document.createElement('canvas').getContext('2d');"
        <> "ctx.font = '48px serif'; const fallback = ctx.measureText('HHHHH').width;"
        <> "ctx.font = '48px Fixture, serif'; const loaded = ctx.measureText('HHHHH').width;"
        <> "if (faces[0]?.status === 'loaded' && Math.abs(fallback - loaded) > 1)"
        <> "  setTimeout(() => { document.body.style.background = 'lime' }, 2000);"
        <> "});"

browserChecks :: Driver -> IO ()
browserChecks driver = withSystemTempDirectory "hanmoto-render-browser" $ \root -> do
  _ <- selfTest driver >>= right
  token <- testToken
  pub <- KindID.genKindID @"pub"
  let writer = filesystemWriter root
      reader = filesystemReader root
      auth = rendererAuthorization token
      seed files = do
        rev <- newRevisionId
        (document, _) <- fixture files
        mapM_
          ( \(_, _, bytes) -> do
              source <- bodyReader bytes
              _ <- writer.createObject (blobKey (hashBytes (Lazy.fromStrict bytes))) (fromIntegral (Bytes.length bytes)) source
              pure ()
          )
          files
        _ <- writeManifest writer (fromIntegral (Lazy.length (encodeManifest document))) pub rev document >>= right
        pure rev
  application <- mkRenderer (settings driver token reader) (pure True)
  navigation <- seed [("index.html", "text/html", "<script>location.href='other.html'</script>"), ("other.html", "text/html", "<h1>Wrong entry</h1>")]
  render application auth pub navigation >>= ((@?= status422) . simpleStatus)
  refresh <- seed [("index.html", "text/html", "<meta http-equiv=refresh content='0; url=other.html'>"), ("other.html", "text/html", "<h1>Wrong entry</h1>")]
  render application auth pub refresh >>= ((@?= status422) . simpleStatus)
  missing <- seed [("index.html", "text/html", "<img src='missing.png'>")]
  render application auth pub missing >>= ((@?= status422) . simpleStatus)
  endless <- seed [("index.html", "text/html", "<script>for(;;){}</script>")]
  render application auth pub endless >>= ((@?= status422) . simpleStatus)
  directory <- getCurrentDirectory
  let project = takeDirectory directory
  architecture <- Bytes.readFile (project </> "docs/artifacts/hanmoto-architecture.html")
  published <- seed [("index.html", "text/html", architecture)]
  response <- render application auth pub published
  response.simpleStatus @?= status200
  lookup hContentType response.simpleHeaders @?= Just "image/webp"
  let image = Lazy.toStrict response.simpleBody
  webpDimensions image @?= Just (1920, 1200)
  Bytes.writeFile (project </> ".dev/renderer-test-architecture.webp") image

call :: Application -> RequestHeaders -> Lazy.ByteString -> IO SResponse
call application headers bytes = runSession (srequest (SRequest incoming bytes)) application
  where
    incoming = (setPath defaultRequest "/render") {requestMethod = methodPost, requestHeaders = headers}

render :: Application -> ByteString -> PublicationId -> RevisionId -> IO SResponse
render application auth publication revision =
  call application [(hAuthorization, auth)] $
    encode (object ["publication" .= KindID.toText publication, "revision" .= revisionIdText revision])

fixture :: [(Text, Text, ByteString)] -> IO (Manifest, ManifestFile)
fixture files = do
  entries <- traverse mkFile files
  case entries of
    first : _ -> (,first) <$> right (makeManifest defaultManifestLimits (Just first.path) entries)
    [] -> assertFailure "Empty fixture"
  where
    mkFile (name, format, bytes) = do
      path <- require (relativePath name)
      media <- require (mediaType format)
      size <- require (byteSize (fromIntegral (Bytes.length bytes)))
      pure (ManifestFile path (hashBytes (Lazy.fromStrict bytes)) size media)

bodyReader :: ByteString -> IO BodyReader
bodyReader bytes = do
  ref <- newIORef bytes
  pure (atomicModifyIORef' ref ("",))

right :: (Show e) => Either e a -> IO a
right = either (assertFailure . show) pure

require :: Maybe a -> IO a
require = maybe (assertFailure "Missing fixture value") pure
