{-# LANGUAGE TemplateHaskell #-}

module Main (main) where

import Control.Concurrent.MVar (modifyMVar_, newMVar, readMVar)
import Control.Exception (AsyncException (ThreadKilled), IOException, throwIO, try)
import Control.Monad (forM, when)
import Data.Aeson (encode, object, (.=))
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Builder (toLazyByteString)
import Data.ByteString.Lazy qualified as Lazy
import Data.FileEmbed (embedFile, makeRelativeToProject)
import Data.Foldable (for_)
import Data.IORef (atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Time (UTCTime, addUTCTime)
import GHC.Clock (getMonotonicTimeNSec)
import Hanmoto.Gateway
import Hanmoto.Publication.Grant
import Hanmoto.Publication.Identity (PublicationId, RevisionId, newRevisionId, revisionIdText)
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Storage
import Hanmoto.Publication.Storage.Filesystem
import Hanmoto.Server.Viewer (serveViewer)
import KansokuTest (GatewayFixture, exporterTests)
import Network.HTTP.Types
import Network.Wai (Application, Request, pathInfo, requestHeaderHost, requestHeaders, requestMethod, responseLBS, responseToStream)
import Network.Wai.Handler.Warp (testWithApplication)
import Network.Wai.Internal (ResponseReceived (..))
import Network.Wai.Test (SResponse (..), defaultRequest, request, runSession, setPath)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readProcessWithExitCode)
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))
import Text.Read (readMaybe)

main :: IO ()
main = do
  browser <- lookupEnv "HANMOTO_BROWSER_ENTRY"
  defaultMain $
    testGroup "content gateway" $
      [ testCase "binds grants, enforces key rotation and bounds withdrawal" gatewayChecks,
        testCase "observes only complete HTML entry GETs" observationChecks,
        exporterTests withExporterFixture
      ]
        <> [testCase "browser isolation and the selection bridge" (exerciseBrowser script) | script <- maybe [] pure browser]

gatewayChecks :: IO ()
gatewayChecks = withFixture $ \fixture -> do
  domain <- requireJust (contentDomain "content.test")
  memberShell <- requireJust (shellOrigin "https://ui.app.test")
  verifiers <- requireRight (newVerifiers [verificationKey fixture.active, verificationKey fixture.previous])
  clock <- newIORef instant
  let settings = GatewaySettings domain (pure verifiers) fixture.reader [memberShell] (readIORef clock) 30 10 50_000
      host = encodeUtf8 (publicationAuthority domain fixture.publication)
      mint signer publication revision lifetime = fst <$> requireRight (mintGrant signer domain instant lifetime publication revision (PrincipalGrant "person"))
  gateway <- mkGateway settings
  token <- mint fixture.active fixture.publication fixture.revision 600
  old <- mint fixture.previous fixture.publication fixture.revision 600
  short <- mint fixture.active fixture.publication fixture.revision 5
  otherRevision <- newRevisionId >>= \revision -> mint fixture.active fixture.publication revision 600
  let path grant name = "/~g/" <> encodeUtf8 grant <> "/" <> name
      call chosen method authority url =
        runSession
          (request ((setPath defaultRequest url) {requestMethod = method, requestHeaders = [(hHost, authority)], requestHeaderHost = Just authority}))
          chosen
      check expected method authority url = do
        response <- call gateway method authority url
        response.simpleStatus @?= expected
        assertHeaders response
        pure response
  redirect <- check status303 methodGet host (path token "")
  lookup hLocation redirect.simpleHeaders @?= Just (path token "guide/index.html")
  served <- check status200 methodGet host (path token "guide/index.html")
  lookup hContentType served.simpleHeaders @?= Just "text/html; charset=utf-8"
  lookup "Cross-Origin-Resource-Policy" served.simpleHeaders @?= Just "same-site"
  assertBool "entry has the author bytes" ("Serving   HTML" `Bytes.isInfixOf` Lazy.toStrict served.simpleBody)
  assertBool "selection bridge is injected" ("hanmoto.selection.connect.v1" `Bytes.isInfixOf` Lazy.toStrict served.simpleBody)
  let originalDigest = hashBytes (Lazy.fromStrict entryHtml)
  readBlob fixture.reader originalDigest (const id) >>= (@?= Right entryHtml)
  assertBool "injection leaves the stored revision digest intact" (hashBytes served.simpleBody /= originalDigest)
  asset <- check status200 methodGet host (path old "guide/style.css")
  asset.simpleBody @?= Lazy.fromStrict stylesheet
  lookup hCacheControl asset.simpleHeaders @?= Just "private, immutable, must-revalidate, max-age=30"
  lookup "Cross-Origin-Resource-Policy" asset.simpleHeaders @?= Just "cross-origin"
  headResponse <- check status200 methodHead host (path token "guide/style.css")
  headResponse.simpleBody @?= ""
  _ <- check status403 methodGet "evil.content.test" (path token "guide/index.html")
  _ <- check status403 methodGet host (path (token <> "z") "guide/index.html")
  _ <- check status404 methodGet host (path otherRevision "guide/index.html")
  _ <- check status404 methodGet host (path token "guide/unlisted.js")
  _ <- check status404 methodGet host (path token "guide%2Fstyle.css")
  _ <- check status405 methodPost host (path token "guide/style.css")

  writeIORef clock (addUTCTime 4 instant)
  nearExpiry <- check status200 methodGet host (path short "guide/style.css")
  lookup hCacheControl nearExpiry.simpleHeaders @?= Just "private, immutable, must-revalidate, max-age=1"
  writeIORef clock (addUTCTime 5 instant)
  _ <- check status410 methodGet host (path short "guide/style.css")

  latest <- requireRight (newVerifiers [verificationKey fixture.active])
  updated <- mkGateway settings {verifiers = pure latest}
  retired <- call updated methodGet host (path old "guide/style.css")
  retired.simpleStatus @?= status403
  assertHeaders retired

  fixture.writer.deleteObject (manifestKey fixture.publication fixture.revision) fixture.generation >>= (@?= Right True)
  _ <- check status200 methodGet host (path token "guide/style.css")
  writeIORef clock (addUTCTime 30 instant)
  _ <- check status404 methodGet host (path token "guide/style.css")
  pure ()

observationChecks :: IO ()
observationChecks = withFixture $ \fixture -> do
  domain <- requireJust (contentDomain "content.test")
  shell <- requireJust (shellOrigin "https://ui.app.test")
  verifiers <- requireRight (newVerifiers [verificationKey fixture.active])
  clock <- newIORef instant
  observations <- newIORef []
  before <- getMonotonicTimeNSec
  let observe view = do
        now <- getMonotonicTimeNSec
        assertBool "stream start precedes successful delivery" (before <= view.startedTick && view.startedTick <= now)
        atomicModifyIORef' observations (\views -> (view {startedTick = 0} : views, ()))
      expect expected = (reverse <$> readIORef observations) >>= (@?= expected)
      settings = GatewaySettings domain (pure verifiers) fixture.reader [shell] (readIORef clock) 30 10 50_000
      host = encodeUtf8 (publicationAuthority domain fixture.publication)
      mint subject revision lifetime = fst <$> requireRight (mintGrant fixture.active domain instant lifetime fixture.publication revision subject)
      incoming method authority grant name = gatewayRequest method authority ("/~g/" <> encodeUtf8 grant <> "/" <> name)
      fetch gateway inbound = runSession (request inbound) gateway
  enabled <- mkGatewayWithObserver settings observe
  disabled <- mkGateway settings
  faulty <- mkGatewayWithObserver settings (const (ioError (userError "observer failed")))
  cancelled <- mkGatewayWithObserver settings (const (throwIO ThreadKilled))
  member <- mint (PrincipalGrant "member") fixture.revision 600
  guest <- mint (ShareGrant "share") fixture.revision 600
  pinned <- mint (PrincipalGrant "member") fixture.nextRevision 600
  short <- mint (PrincipalGrant "member") fixture.revision 5
  let entry grant = incoming methodGet host grant "guide/index.html"
  for_ [disabled, faulty] $ \gateway -> do
    _ <- fetch gateway (incoming methodGet host member "")
    pure ()
  redirect <- fetch enabled (incoming methodGet host member "")
  redirect.simpleStatus @?= status303
  expect []
  entryPathUrl <- requireJust (lookup hLocation redirect.simpleHeaders)
  -- WAI may buffer the last builder until the application flushes.
  _ <- enabled (gatewayRequest methodGet host entryPathUrl) $ \response -> do
    let (status, _, withBody) = responseToStream response
    status @?= status200
    withBody $ \body ->
      body
        (\builder -> Lazy.length (toLazyByteString builder) `seq` expect [])
        (expect [] >> writeIORef clock (addUTCTime 1 instant))
    pure ResponseReceived
  let firstView = ArtifactView fixture.publication fixture.revision (addUTCTime 1 instant) 0
      nextView = firstView {revisionId = fixture.nextRevision}
  expect [firstView]
  baseline <- fetch disabled (entry member)
  lookup hContentLength baseline.simpleHeaders @?= Just (encodeUtf8 (Text.pack (show (Lazy.length baseline.simpleBody))))
  mapM_ (\gateway -> fetch gateway (entry guest) >>= (@?= baseline)) [enabled, faulty]
  fetch enabled (entry member) >>= (@?= baseline)
  pin <- fetch enabled (entry pinned)
  pin.simpleStatus @?= status200
  let completed = [firstView, firstView, firstView, nextView]
  expect completed
  interruption <- try @AsyncException (fetch cancelled (entry member))
  interruption @?= Left ThreadKilled
  let excluded =
        [ (status200, incoming methodHead host member "guide/index.html"),
          (status200, incoming methodGet host member "guide/style.css"),
          (status200, incoming methodGet host member "guide/secondary.html"),
          (status404, incoming methodGet host member "guide/unknown"),
          (status403, incoming methodGet "wrong.content.test" member "guide/index.html"),
          (status410, entry short)
        ]
  writeIORef clock (addUTCTime 5 instant)
  for_ excluded $ \(status, inbound) -> do
    reply <- fetch enabled inbound
    reply.simpleStatus @?= status
  let entryKey = blobKey (hashBytes (Lazy.fromStrict entryHtml))
      withEntryPull change =
        fixture.reader
          { openObject = \key generation use ->
              withObject fixture.reader key generation $ \info pull ->
                use info (if key == entryKey then change pull else pull)
          }
  truncated <- mkGatewayWithObserver settings {Hanmoto.Gateway.reader = withEntryPull (const (pure ""))} observe
  _ <- fetch truncated (entry member)
  broken <- mkGatewayWithObserver settings {Hanmoto.Gateway.reader = withEntryPull (const (ioError (userError "read interrupted")))} observe
  result <- try @IOException (fetch broken (entry member))
  assertBool "interrupted storage read exits the stream" (either (const True) (const False) result)
  for_ [False, True] $ \failOnFlush -> do
    let aborted = ioError (userError "send interrupted")
    failure <- try @IOException $ enabled (entry member) $ \response -> do
      let (status, _, withBody) = responseToStream response
      status @?= status200
      withBody $ \body ->
        body
          (\builder -> when (not failOnFlush && "hanmoto.selection.connect.v1" `Bytes.isInfixOf` Lazy.toStrict (toLazyByteString builder)) aborted)
          (if failOnFlush then aborted else pure ())
      pure ResponseReceived
    assertBool "failed write exits the stream" (either (const True) (const False) failure)
  expect completed
  fixture.writer.deleteObject (manifestKey fixture.publication fixture.revision) fixture.generation >>= (@?= Right True)
  writeIORef clock (addUTCTime 30 instant)
  withdrawn <- fetch enabled (entry member)
  withdrawn.simpleStatus @?= status404
  expect completed

gatewayRequest :: Method -> ByteString -> ByteString -> Request
gatewayRequest method authority url =
  (setPath defaultRequest url) {requestMethod = method, requestHeaders = [(hHost, authority)], requestHeaderHost = Just authority}

withExporterFixture :: (ArtifactView -> GatewayFixture -> IO ()) -> IO ()
withExporterFixture exercise = withFixture $ \fixture -> do
  domain <- requireJust (contentDomain "content.test")
  shell <- requireJust (shellOrigin "https://viewer.example.test")
  verifiers <- requireRight (newVerifiers [verificationKey fixture.active])
  (grant, _) <- requireRight (mintGrant fixture.active domain instant 600 fixture.publication fixture.revision (PrincipalGrant "fixtureSubject"))
  let settings = GatewaySettings domain (pure verifiers) fixture.reader [shell] (pure instant) 30 10 50_000
      host = encodeUtf8 (publicationAuthority domain fixture.publication)
      inbound filename =
        let base = gatewayRequest methodGet host ("/~g/" <> encodeUtf8 grant <> "/guide/" <> filename)
         in base {requestHeaders = (hAuthorization, "Bearer browserFixture") : (hUserAgent, "browserFixture") : (hCookie, "cookieFixture") : (hReferer, "https://secret.example.test") : ("X-Forwarded-For", "192.0.2.133") : ("X-Fixture", "inboundFixture") : requestHeaders base}
  exercise (ArtifactView fixture.publication fixture.revision instant 0) $ \observe -> do
    gateway <- mkGatewayWithObserver settings observe
    let get filename = do
          response <- runSession (request (inbound filename)) gateway
          response.simpleStatus @?= status200
    pure (get "index.html", get "style.css")

assertHeaders :: SResponse -> IO ()
assertHeaders response = for_ required $ \name ->
  assertBool "every gateway response has isolation headers" (lookup name response.simpleHeaders /= Nothing)
  where
    required = ["Content-Security-Policy", "X-Content-Type-Options", "Referrer-Policy", "Cross-Origin-Opener-Policy", "Cross-Origin-Resource-Policy", "Permissions-Policy", "Cache-Control"]

exerciseBrowser :: FilePath -> IO ()
exerciseBrowser script = withFixture $ \fixture -> do
  active <- newMVar Nothing
  clock <- newIORef instant
  revoked <- newIORef False
  let publication = KindID.toText fixture.publication
      revision = revisionIdText fixture.revision
      memberApi domain inbound respond = do
        denied <- readIORef revoked
        if lookup hAuthorization (requestHeaders inbound) /= Just "Bearer viewer-fixture-token"
          then respond (responseLBS status401 [] "")
          else
            if denied
              then respond (responseLBS status403 [] "")
              else case (requestMethod inbound, pathInfo inbound) of
                ("GET", ["v1", "publications", pub]) | pub == publication -> reply (object ["summary" .= object ["title" .= ("Browser report" :: Text), "current" .= object ["revision" .= revision]]])
                ("GET", ["v1", "publications", pub, "current"]) | pub == publication -> revisionReply
                ("GET", ["v1", "publications", pub, "revisions", rev]) | pub == publication && rev == revision -> revisionReply
                ("POST", ["v1", "publications", pub, "revisions", rev, "view-grant"]) | pub == publication && rev == revision -> do
                  now <- readIORef clock
                  (token, claims) <- requireRight (mintGrant fixture.active domain now 5 fixture.publication fixture.revision (PrincipalGrant "browser"))
                  reply (object ["url" .= grantUrl token claims, "expiresAt" .= grantExpiry claims])
                _ -> respond (responseLBS status404 [] "")
        where
          revisionReply = reply (object ["revision" .= revision, "sequence" .= (1 :: Int)])
          reply value = respond (responseLBS status200 [(hContentType, "application/json")] (encode value))
      application :: Application
      application inbound respond = case pathInfo inbound of
        [".fixture", portText] | Just (_ :: Int) <- readMaybe (Text.unpack portText) -> do
          domain <- requireJust (contentDomain ("content.test:" <> portText))
          origin <- requireJust (shellOrigin ("https://ui.app.test:" <> portText))
          verifiers <- requireRight (newVerifiers [verificationKey fixture.active])
          gateway <- mkGateway (GatewaySettings domain (pure verifiers) fixture.reader [origin] (readIORef clock) 30 10 50_000)
          let serve inbound' = case pathInfo inbound' of
                "~g" : _ -> gateway inbound'
                _ -> serveViewer domain (memberApi domain) inbound'
          modifyMVar_ active (const (pure (Just serve)))
          (token, claims) <- requireRight (mintGrant fixture.active domain instant 600 fixture.publication fixture.revision (PrincipalGrant "browser"))
          (next, nextClaims) <- requireRight (mintGrant fixture.active domain instant 600 fixture.publication fixture.nextRevision (PrincipalGrant "browser"))
          (second, other) <- requireRight (mintGrant fixture.active domain instant 600 fixture.otherPublication fixture.otherRevision (PrincipalGrant "browser"))
          respond $
            responseLBS status200 [(hContentType, "application/json")] $
              encode $
                object
                  [ "entry" .= grantUrl token claims,
                    "nextEntry" .= grantUrl next nextClaims,
                    "nextRevision" .= revisionIdText fixture.nextRevision,
                    "other" .= grantUrl second other,
                    "publication" .= publication,
                    "revision" .= revision
                  ]
        [".fixture", "revoke-member"] -> do
          writeIORef revoked True
          respond (responseLBS status204 [] "")
        [".fixture", "advance", amount] | Just seconds <- readMaybe (Text.unpack amount) -> do
          writeIORef clock (addUTCTime (fromInteger seconds) instant)
          respond (responseLBS status204 [] "")
        [".fixture", "withdraw"] -> do
          fixture.writer.deleteObject (manifestKey fixture.publication fixture.revision) fixture.generation >>= (@?= Right True)
          respond (responseLBS status204 [] "")
        _ -> readMVar active >>= maybe (respond (responseLBS status404 [] "")) (\gateway -> gateway inbound respond)
  testWithApplication (pure application) $ \port -> do
    (outcome, _, diagnostics) <- readProcessWithExitCode "node" [script, show port] ""
    case outcome of
      ExitSuccess -> pure ()
      ExitFailure code -> assertFailure ("Browser isolation process exited " <> show code <> ". " <> diagnostics)

data Fixture = Fixture
  { reader :: !ObjectReader,
    writer :: !ObjectWriter,
    publication :: !PublicationId,
    revision :: !RevisionId,
    nextRevision :: !RevisionId,
    otherPublication :: !PublicationId,
    otherRevision :: !RevisionId,
    generation :: !Generation,
    active :: !GrantSigner,
    previous :: !GrantSigner
  }

withFixture :: (Fixture -> IO a) -> IO a
withFixture action = withSystemTempDirectory "hanmoto-gateway" $ \root -> do
  let writer = filesystemWriter root
  publication <- KindID.genKindID @"pub"
  revision <- newRevisionId
  nextRevision <- newRevisionId
  other <- KindID.genKindID @"pub"
  otherRevision <- newRevisionId
  active <- requireRight (newSigner "active" (Bytes.replicate 32 8))
  previous <- requireRight (newSigner "previous" (Bytes.replicate 32 7))
  let script = "window.wasLoaded = true; window.readParent = (() => { try { return parent.document.cookie; } catch { return 'blocked'; } })(); window.localAvailability = (() => { try { localStorage.getItem('secret'); return 'available'; } catch { return 'blocked'; } })();"
      files = [("guide/index.html", "text/html", entryHtml), ("guide/secondary.html", "text/html", "<p>Secondary page</p>"), ("guide/style.css", "text/css", stylesheet), ("guide/page.js", "text/javascript", script), ("guide/fixture.woff2", "font/woff2", fixtureFont)]
  entries <- forM files (writeAsset writer)
  index <- requireJust (relativePath "guide/index.html")
  manifest <- requireRight (makeManifest defaultManifestLimits (Just index) entries)
  stored <- writeManifest writer 50_000 publication revision manifest >>= requireRight
  nextEntry <- writeAsset writer ("guide/index.html", "text/html", "<p id=quote>New revision</p>")
  nextManifest <- requireRight (makeManifest defaultManifestLimits (Just index) [nextEntry])
  _ <- writeManifest writer 50_000 publication nextRevision nextManifest >>= requireRight
  _ <- writeManifest writer 50_000 other otherRevision manifest >>= requireRight
  action (Fixture (filesystemReader root) writer publication revision nextRevision other otherRevision stored.generation active previous)

entryHtml :: ByteString
entryHtml = encodeUtf8 "<!doctype html><html><head><link rel=stylesheet href=style.css><script src=page.js defer></script></head><body><p>🧭 <span hidden>secret</span><span id=quote>Serving   HTML</span> tail</p></body></html>"

stylesheet :: ByteString
stylesheet = "@font-face { font-family: Fixture; src: url(fixture.woff2) format('woff2'); } p { color: rgb(14, 82, 169); font-family: Fixture, sans-serif; }"

-- Original single-glyph font for proving that opaque frames load relative fonts.
fixtureFont :: ByteString
fixtureFont = $(makeRelativeToProject "test/fixture.woff2" >>= embedFile)

writeAsset :: ObjectWriter -> (Text, Text, ByteString) -> IO ManifestFile
writeAsset writer (name, contentType, content) = do
  path <- requireJust (relativePath name)
  media <- requireJust (mediaType contentType)
  size <- requireJust (byteSize (toInteger (Bytes.length content)))
  let digest = hashBytes (Lazy.fromStrict content)
  source <- newIORef content
  _ <- writer.createObject (blobKey digest) (sizeBytes size) (atomicModifyIORef' source (Bytes.empty,)) >>= requireRight
  pure (ManifestFile path digest size media)

instant :: UTCTime
instant = read "2026-11-25 08:00:00 UTC"

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure

requireJust :: Maybe a -> IO a
requireJust = maybe (assertFailure "Missing fixture data") pure
