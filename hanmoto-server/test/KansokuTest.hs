module KansokuTest (GatewayFixture, exporterTests) where

import Control.Concurrent (Chan, modifyMVar, newChan, newEmptyMVar, newMVar, putMVar, readChan, readMVar, threadDelay, writeChan)
import Control.Monad (forM_, replicateM_)
import Data.Aeson (Value, decode, encode, object, withObject, (.:), (.=))
import Data.Aeson.Types (parseMaybe)
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.KindID qualified as KindID
import Data.List (nub)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (addUTCTime)
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import Hanmoto.Gateway (ArtifactView (..))
import Hanmoto.Gateway.Kansoku
import Hanmoto.Publication.Identity (revisionIdText)
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Types
import Network.Wai (Application, pathInfo, requestHeaders, requestMethod, responseLBS, responseRaw, strictRequestBody)
import Network.Wai.Handler.Warp (testWithApplication)
import System.Timeout (timeout)
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

-- Given an observer, the fixture provides fresh network-equivalent GETs for its entry and an asset.
type GatewayFixture = (ArtifactView -> IO ()) -> IO (IO (), IO ())

data Captured = Captured
  { body :: !Lazy.ByteString,
    arrived :: !Word64
  }

data Action
  = Accept
  | Reject !Status
  | Unavailable !Bool
  | Throttle !ByteString
  | LoseResponse
  | MalformedAck
  | OversizedAck
  | Wait !(IO ())
  | WaitThenRetry !(IO ())

exporterTests :: ((ArtifactView -> GatewayFixture -> IO ()) -> IO ()) -> TestTree
exporterTests fixture =
  testGroup
    "Kansoku exporter"
    [ testCase "retries the same event after a lost response and assigns a new ID to a reload" $
        fixture $ \view gateway ->
          withAllowedRecorder [LoseResponse, Accept, Accept] $ \start requests _ ->
            start $ \offer -> do
              (entry, _) <- gateway offer
              entry
              first <- await requests
              second <- await requests
              second.body @?= first.body
              entry
              third <- await requests
              firstId <- eventId first
              thirdId <- eventId third
              assertBool "repeated delivery has a new event ID" (firstId /= thirdId)
              mapM_ (assertFields view) [first, third],
      testCase "bounds response reads and retries only transient responses" $
        fixture $ \view _ ->
          withAllowedRecorder [Throttle "1", Unavailable True, Accept, Reject status400, Reject status401, MalformedAck, OversizedAck, Reject status302, Unavailable False, Throttle "60", Accept] $ \start requests reports ->
            start $ \offer -> do
              offer view
              first <- await requests
              throttled <- await requests
              retried <- await requests
              assertBool "honors Retry-After" (throttled.arrived - first.arrived >= 1_000_000_000)
              mapM_ ((@?= first.body) . (.body)) [throttled, retried]
              original <- eventId first
              ids <- traverse (\_ -> offer view >> await requests >>= eventId) [1 .. (8 :: Int)]
              assertBool "terminal responses advance to the next queued event" (all (/= original) ids && nub ids == ids)
              waitForStat reports "failed=",
      testCase "retries a response that exceeds its attempt deadline" $
        fixture $ \view _ -> do
          release <- newEmptyMVar
          withAllowedRecorder [Wait (readMVar release), Accept] $ \start requests _ ->
            start $ \offer -> do
              offer view
              first <- await requests
              second <- await requests
              putMVar release ()
              second.body @?= first.body
              assertBool "request times out and retries within the test deadline" (second.arrived - first.arrived >= 2_000_000_000),
      testCase "fails closed on disabled and unavailable policy, including a timed-out lookup" $
        fixture $ \view gateway -> do
          policies <-
            newMVar
              [ pure (Just (ExportPolicy False Nothing)),
                pure (Just (ExportPolicy True (Just 0))),
                pure (Just (ExportPolicy True (Just (-1)))),
                pure Nothing,
                threadDelay 5_000_000 >> pure allowed,
                pure allowed
              ]
          let lookupPolicy publication = do
                publication @?= view.publicationId
                action <- modifyMVar policies $ \case
                  next : rest -> pure (rest, next)
                  [] -> assertFailure "unexpected policy lookup"
                action
          withRecorder lookupPolicy [Accept] $ \start requests _ ->
            start $ \offer -> do
              (entry, asset) <- gateway offer
              replicateM_ 5 entry
              asset
              let lastView = view {completedAt = addUTCTime 600 view.completedAt}
              offer lastView
              captured <- await requests
              assertFields lastView captured
              extra <- timeout 100_000 (readChan requests)
              fmap (const ()) extra @?= Nothing,
      testCase "rechecks policy on retry and drops observations from an earlier enabled interval" $
        fixture $ \view _ -> do
          release <- newEmptyMVar
          policy <- newIORef (pure allowed)
          let lookupPolicy publication = do
                publication @?= view.publicationId
                readIORef policy >>= id
          withRecorder lookupPolicy [WaitThenRetry (readMVar release), Accept] $ \start requests _ ->
            start $ \offer -> do
              markBefore <- getMonotonicTimeNSec
              offer view {startedTick = markBefore}
              first <- await requests
              writeIORef policy (pure (Just (ExportPolicy False Nothing)))
              markDisabled <- getMonotonicTimeNSec
              offer view {startedTick = markDisabled, completedAt = addUTCTime 3_600 view.completedAt}
              enabled <- getMonotonicTimeNSec
              writeIORef policy $ do
                now <- getMonotonicTimeNSec
                pure (Just (ExportPolicy True (Just (fromIntegral ((now - enabled) `div` 1_000)))))
              threadDelay 1_000
              later <- getMonotonicTimeNSec
              let fresh = view {startedTick = later, completedAt = addUTCTime (-3_600) view.completedAt}
              offer fresh
              putMVar release ()
              second <- await requests
              assertFields fresh second
              firstId <- eventId first
              secondId <- eventId second
              assertBool "the failed event was never retried after re-enable" (firstId /= secondId)
              extra <- timeout 100_000 (readChan requests)
              fmap (const ()) extra @?= Nothing,
      testCase "keeps gateway reads available with a full queue and discards backlog on shutdown" $
        fixture $ \_ gateway -> do
          release <- newEmptyMVar
          withAllowedRecorder [Wait (readMVar release)] $ \start requests reports -> do
            within 1_900_000 $ start $ \offer -> do
              (entry, asset) <- gateway offer
              entry
              _ <- await requests
              replicateM_ 256 entry
              entry
              asset
              waitForStat reports "dropped=1"
            putMVar release ()
            absent <- timeout 400_000 (readChan requests)
            assertBool "no backlog is drained after shutdown" (case absent of Nothing -> True; Just _ -> False)
    ]

type StartSender = ((ArtifactView -> IO ()) -> IO ()) -> IO ()

allowed :: Maybe ExportPolicy
allowed = Just (ExportPolicy True Nothing)

withAllowedRecorder :: [Action] -> (StartSender -> Chan Captured -> Chan Text -> IO ()) -> IO ()
withAllowedRecorder = withRecorder (const (pure allowed))

withRecorder :: PolicyLookup -> [Action] -> (StartSender -> Chan Captured -> Chan Text -> IO ()) -> IO ()
withRecorder policy actions use = do
  remaining <- newMVar actions
  requests <- newChan
  reports <- newChan
  let application :: Application
      application incoming respond = do
        methodPost @?= requestMethod incoming
        pathInfo incoming @?= ["v1", "events"]
        let headers = requestHeaders incoming
        lookup hAuthorization headers @?= Just "Bearer ksk_w_fixtureSecret"
        lookup hUserAgent headers @?= Just "hanmoto-gateway"
        lookup hAccept headers @?= Just "application/json, application/problem+json"
        lookup hContentType headers @?= Just "application/json"
        forM_ [hCookie, hReferer, "X-Forwarded-For", "X-Fixture"] $ \header ->
          lookup header headers @?= Nothing
        captured <- Captured <$> strictRequestBody incoming <*> getMonotonicTimeNSec
        action <- modifyMVar remaining $ \case
          next : rest -> pure (rest, next)
          [] -> pure ([], Accept)
        writeChan requests captured
        let reply status fields value = respond (responseLBS status fields value)
            problem status fields retryable =
              reply status ((hContentType, "application/problem+json") : fields) $
                encode (object ["retryable" .= retryable, "detail" .= ("remoteSecret /~g/unusedGrant" :: Text)])
            ack = do
              identifier <- eventId captured
              reply status202 [(hContentType, "application/json")] (encode (object ["accepted" .= (1 :: Int), "eventId" .= identifier]))
        case action of
          Accept -> ack
          Reject status -> problem status [(hLocation, "/fixture-redirect")] False
          Unavailable retryable -> problem status503 [] retryable
          Throttle seconds -> problem status429 [("Retry-After", seconds)] True
          LoseResponse -> respond (responseRaw (\_ _ -> pure ()) (responseLBS status500 [] ""))
          MalformedAck -> reply status202 [] "{\"accepted\":1,\"eventId\":\"unrelated\"}"
          OversizedAck -> reply status202 [] (Lazy.replicate 10_000 32)
          Wait release -> release >> ack
          WaitThenRetry release -> release >> problem status503 [] True
  testWithApplication (pure application) $ \port -> do
    manager <- HTTP.newManager HTTP.defaultManagerSettings {HTTP.managerRetryableException = const False}
    endpoint <- HTTP.parseRequest ("http://127.0.0.1:" <> show port)
    collector <- require (httpsOrigin "https://collector.example.test")
    viewer <- require (httpsOrigin "https://viewer.example.test")
    key <- require (kansokuWriteKey "ksk_w_fixtureSecret")
    let start = withKansokuSender manager endpoint (KansokuSettings collector key viewer) policy (10_000, writeChan reports)
    use start requests reports

await :: Chan a -> IO a
await = within 5_000_000 . readChan

within :: Int -> IO a -> IO a
within deadline action = timeout deadline action >>= require

require :: Maybe a -> IO a
require = maybe (assertFailure "Expected fixture value before deadline") pure

eventId :: Captured -> IO Text
eventId captured = require $ decode @Value captured.body >>= parseMaybe (withObject "event" (.: "eventId"))

assertFields :: ArtifactView -> Captured -> IO ()
assertFields view captured = do
  identifier <- eventId captured
  let route = "https://viewer.example.test/publications/" <> KindID.toText view.publicationId <> "/revisions/" <> revisionIdText view.revisionId
  decode captured.body
    @?= Just (object ["eventId" .= identifier, "eventName" .= ("page_view" :: Text), "schemaVersion" .= (2 :: Int), "source" .= ("service" :: Text), "sourceService" .= ("hanmoto" :: Text), "occurredAt" .= view.completedAt, "receivedAt" .= view.completedAt, "url" .= route, "properties" .= object ["url" .= route, "publication" .= KindID.toText view.publicationId, "revision" .= revisionIdText view.revisionId], "context" .= object []])

waitForStat :: Chan Text -> Text -> IO ()
waitForStat reports wanted = within 500_000 loop
  where
    loop = do
      line <- readChan reports
      case Text.words line of
        [scope, component, queued, sent, dropped, failed] -> do
          scope @?= "hanmoto-gateway"
          component @?= "kansoku"
          forM_ (zip ["queued=", "sent=", "dropped=", "failed="] [queued, sent, dropped, failed]) $ \(prefix, field) -> do
            number <- require (Text.stripPrefix prefix field)
            assertBool "diagnostics contain only counter values" (not (Text.null number) && Text.all (\n -> n >= '0' && n <= '9') number)
          let fields = [queued, sent, dropped, failed]
          if any (\field -> wanted `Text.isPrefixOf` field && not ("=0" `Text.isSuffixOf` field)) fields
            then pure ()
            else loop
        _ -> assertFailure "Unexpected exporter diagnostic structure"
