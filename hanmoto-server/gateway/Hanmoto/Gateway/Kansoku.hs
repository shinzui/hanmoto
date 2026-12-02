module Hanmoto.Gateway.Kansoku
  ( HttpsOrigin,
    httpsOrigin,
    KansokuWriteKey,
    kansokuWriteKey,
    KansokuSettings (..),
    PolicyLookup,
    ExportPolicy (..),
    withKansokuExporter,
    withKansokuSender,
  )
where

import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (withAsync)
import Control.Concurrent.STM (atomically, isFullTBQueue, modifyTVar', newTBQueueIO, newTVarIO, readTBQueue, readTVar, writeTBQueue, writeTVar)
import Control.Exception (IOException, try)
import Control.Monad (forever, guard, unless, void)
import Data.Aeson (Value, eitherDecodeStrict', encode, object, withObject, (.:), (.=))
import Data.Aeson.Types (Parser, parseMaybe)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Char8 qualified as Char8
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Text.IO qualified as TextIO
import Data.Time (UTCTime, defaultTimeLocale, diffUTCTime, getCurrentTime, parseTimeM)
import Data.UUID qualified as UUID
import Data.UUID.V4 qualified as UUID.V4
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import Hanmoto.Gateway (ArtifactView (..))
import Hanmoto.Publication.Analytics (PolicyReaderToken, policyAuthorization)
import Hanmoto.Publication.Identity (PublicationId, revisionIdText)
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Client.TLS (tlsManagerSettings)
import Network.HTTP.Types (hAccept, hAuthorization, hContentType, hUserAgent, methodGet, methodPost, statusCode)
import Network.URI (URI (..), URIAuth (..), parseURI)
import System.IO (stderr)
import System.Timeout (timeout)
import Text.Read (readMaybe)

newtype HttpsOrigin = HttpsOrigin Text

httpsOrigin :: Text -> Maybe HttpsOrigin
httpsOrigin input = do
  uri <- parseURI (Text.unpack input)
  authority <- uri.uriAuthority
  guard (uri.uriScheme == "https:")
  guard (null authority.uriUserInfo && not (null authority.uriRegName))
  guard (all null [uri.uriPath, uri.uriQuery, uri.uriFragment])
  case authority.uriPort of
    "" -> pure ()
    ':' : port -> do
      number <- readMaybe @Int port
      guard (number > 0 && number <= 65_535 && all isDigit port)
    _ -> Nothing
  pure (HttpsOrigin input)

newtype KansokuWriteKey = KansokuWriteKey ByteString

kansokuWriteKey :: Text -> Maybe KansokuWriteKey
kansokuWriteKey value = do
  suffix <- Text.stripPrefix "ksk_w_" value
  guard (not (Text.null suffix) && Text.all valid suffix)
  pure (KansokuWriteKey (encodeUtf8 value))
  where
    valid char = isAsciiLower char || isAsciiUpper char || isDigit char || char == '-' || char == '_'

data KansokuSettings = KansokuSettings !HttpsOrigin !KansokuWriteKey !HttpsOrigin

data ExportPolicy = ExportPolicy !Bool !(Maybe Int64)

type PolicyLookup = PublicationId -> IO (Maybe ExportPolicy)

withKansokuExporter :: KansokuSettings -> HttpsOrigin -> PolicyReaderToken -> ((ArtifactView -> IO ()) -> IO a) -> IO a
withKansokuExporter settings@(KansokuSettings (HttpsOrigin collector) _ _) (HttpsOrigin management) policyToken use = do
  endpoint <- HTTP.parseRequest (Text.unpack collector)
  policyEndpoint <- HTTP.parseRequest (Text.unpack management)
  let managerSettings =
        HTTP.managerSetProxy HTTP.noProxy $
          tlsManagerSettings {HTTP.managerRetryableException = const False}
  manager <- HTTP.newManager managerSettings
  withKansokuSender manager endpoint settings (lookupPolicy manager policyEndpoint policyToken) (60 * 1_000_000, TextIO.hPutStrLn stderr) use

lookupPolicy :: HTTP.Manager -> HTTP.Request -> PolicyReaderToken -> PolicyLookup
lookupPolicy manager endpoint token publication = do
  let request =
        endpoint
          { HTTP.method = methodGet,
            HTTP.path = "/internal/publications/" <> encodeUtf8 (KindID.toText publication) <> "/analytics",
            HTTP.requestHeaders = [(hAuthorization, policyAuthorization token), (hAccept, "application/json")],
            HTTP.redirectCount = 0,
            HTTP.decompress = const False,
            HTTP.checkResponse = \_ _ -> pure (),
            HTTP.responseTimeout = HTTP.responseTimeoutMicro policyTimeout
          }
  HTTP.withResponse request manager $ \response ->
    if statusCode (HTTP.responseStatus response) == 200
      then do
        body <- readBounded (HTTP.responseBody response)
        pure (body >>= decodeField (withObject "publication analytics policy" (\fields -> ExportPolicy <$> fields .: "analyticsEnabled" <*> fields .: "enabledForMicros")))
      else pure Nothing

policyTimeout :: Int
policyTimeout = 1_000_000

data Counts = Counts
  { queued :: !Word64,
    sent :: !Word64,
    dropped :: !Word64,
    failed :: !Word64
  }
  deriving stock (Eq)

withKansokuSender ::
  HTTP.Manager ->
  HTTP.Request ->
  KansokuSettings ->
  PolicyLookup ->
  (Int, Text -> IO ()) ->
  ((ArtifactView -> IO ()) -> IO a) ->
  IO a
withKansokuSender manager endpoint (KansokuSettings _ (KansokuWriteKey key) (HttpsOrigin viewer)) policy (reportInterval, report) use = do
  queue <- newTBQueueIO 256
  counts <- newTVarIO emptyCounts
  let offer view = do
        admitted <- getMonotonicTimeNSec
        atomically $ do
          full <- isFullTBQueue queue
          if full
            then modifyTVar' counts (\c -> c {dropped = c.dropped + 1})
            else do
              writeTBQueue queue (admitted, view)
              modifyTVar' counts (\c -> c {queued = c.queued + 1})
      send = forever $ do
        (admitted, view) <- atomically (readTBQueue queue)
        eventId <- UUID.toText <$> UUID.V4.nextRandom
        let body = encodeView viewer eventId view
            request = requestFor endpoint key body
        delivered <- deliver manager policy view admitted eventId request
        atomically $ modifyTVar' counts $ \c ->
          if delivered then c {sent = c.sent + 1} else c {failed = c.failed + 1}
      diagnostics = forever $ do
        threadDelay reportInterval
        snapshot <- atomically $ do
          current <- readTVar counts
          writeTVar counts emptyCounts
          pure current
        unless (snapshot == emptyCounts) $
          void (try @IOException (report (formatCounts snapshot)))
  -- Shutdown cancels the sender and discards queued work.
  withAsync diagnostics $ \_ -> withAsync send $ \_ -> use offer

emptyCounts :: Counts
emptyCounts = Counts 0 0 0 0

formatCounts :: Counts -> Text
formatCounts counts =
  Text.unwords
    [ "hanmoto-gateway kansoku",
      "queued=" <> number counts.queued,
      "sent=" <> number counts.sent,
      "dropped=" <> number counts.dropped,
      "failed=" <> number counts.failed
    ]
  where
    number = Text.pack . show

encodeView :: Text -> Text -> ArtifactView -> Lazy.ByteString
encodeView viewer eventId view =
  let url = viewer <> "/publications/" <> KindID.toText view.publicationId <> "/revisions/" <> revisionIdText view.revisionId
   in encode $
        object
          [ "eventId" .= eventId,
            "eventName" .= ("page_view" :: Text),
            "schemaVersion" .= (2 :: Int),
            "source" .= ("service" :: Text),
            "sourceService" .= ("hanmoto" :: Text),
            "occurredAt" .= view.completedAt,
            "receivedAt" .= view.completedAt,
            "url" .= url,
            "properties" .= object ["url" .= url, "publication" .= KindID.toText view.publicationId, "revision" .= revisionIdText view.revisionId],
            "context" .= object []
          ]

requestFor :: HTTP.Request -> ByteString -> Lazy.ByteString -> HTTP.Request
requestFor endpoint key body =
  endpoint
    { HTTP.method = methodPost,
      HTTP.path = "/v1/events",
      HTTP.queryString = "",
      HTTP.requestHeaders =
        [ (hAuthorization, "Bearer " <> key),
          (hContentType, "application/json"),
          (hAccept, "application/json, application/problem+json"),
          (hUserAgent, "hanmoto-gateway")
        ],
      HTTP.requestBody = HTTP.RequestBodyLBS body,
      HTTP.redirectCount = 0,
      HTTP.decompress = const False,
      HTTP.checkResponse = \_ _ -> pure (),
      HTTP.responseTimeout = HTTP.responseTimeoutMicro attemptTimeout
    }

data Attempt = Delivered | TerminalFailure | Retry !(Maybe ByteString)

attemptTimeout :: Int
attemptTimeout = 2_000_000

deliver :: HTTP.Manager -> PolicyLookup -> ArtifactView -> Word64 -> Text -> HTTP.Request -> IO Bool
deliver manager policy view admitted eventId request = go [250_000, 500_000]
  where
    remainingTime = do
      now <- getMonotonicTimeNSec
      let elapsed = (now - admitted) `div` 1_000
      pure (30_000_000 - fromIntegral (min 30_000_000 elapsed))
    go backoffs = do
      remaining <- remainingTime
      if remaining <= 0
        then pure False
        else do
          decision <- timeout (min remaining policyTimeout) (try @HTTP.HttpException (policy view.publicationId))
          now <- getMonotonicTimeNSec
          case decision of
            Just (Right (Just allowed)) | permitsView allowed now view.startedTick -> send backoffs
            _ -> pure False
    send backoffs = do
      remaining <- remainingTime
      if remaining <= 0
        then pure False
        else do
          result <- timeout (min remaining attemptTimeout) (try @HTTP.HttpException (attempt manager eventId request))
          case result of
            Just (Right Delivered) -> pure True
            Just (Right TerminalFailure) -> pure False
            Just (Right (Retry after)) -> retry backoffs after
            _ -> retry backoffs Nothing
    retry [] _ = pure False
    retry (backoff : rest) after = do
      now <- getCurrentTime
      budget <- remainingTime
      let wait = max backoff (maybe 0 (retryDelay now) after)
      if wait >= budget
        then pure False
        else threadDelay wait >> go rest

-- Compare after receiving the decision to include response transit time.
-- Using the start of the stream also excludes a delivery spanning re-enable.
permitsView :: ExportPolicy -> Word64 -> Word64 -> Bool
permitsView (ExportPolicy enabled duration) now started =
  enabled
    && started <= now
    && maybe True (\elapsed -> toInteger (now - started) < 1_000 * toInteger elapsed) duration

attempt :: HTTP.Manager -> Text -> HTTP.Request -> IO Attempt
attempt manager eventId request = HTTP.withResponse request manager $ \response ->
  case statusCode (HTTP.responseStatus response) of
    202 -> do
      body <- readBounded (HTTP.responseBody response)
      pure $ if maybe False (matchesAck eventId) body then Delivered else TerminalFailure
    429 -> pure (Retry (lookup "Retry-After" (HTTP.responseHeaders response)))
    503 -> do
      body <- readBounded (HTTP.responseBody response)
      let retryable = body >>= decodeField (withObject "Kansoku problem" (.: "retryable"))
      pure $ if retryable == Just False then TerminalFailure else Retry Nothing
    502 -> pure (Retry Nothing)
    504 -> pure (Retry Nothing)
    _ -> pure TerminalFailure

readBounded :: HTTP.BodyReader -> IO (Maybe ByteString)
readBounded pull = go 4_096 []
  where
    go remaining chunks = do
      chunk <- pull
      if Bytes.null chunk
        then pure (Just (Bytes.concat (reverse chunks)))
        else
          if Bytes.length chunk > remaining
            then pure Nothing
            else go (remaining - Bytes.length chunk) (chunk : chunks)

matchesAck :: Text -> ByteString -> Bool
matchesAck eventId body =
  decodeField (withObject "Kansoku acknowledgement" (\fields -> (,) <$> fields .: "accepted" <*> fields .: "eventId")) body
    == Just (1 :: Int, eventId)

decodeField :: (Value -> Parser a) -> ByteString -> Maybe a
decodeField parse body = either (const Nothing) (parseMaybe parse) (eitherDecodeStrict' body)

retryDelay :: UTCTime -> ByteString -> Int
retryDelay now raw =
  let value = Char8.unpack (Char8.strip raw)
      seconds = case readMaybe @Integer value of
        Just delay -> fromInteger delay
        Nothing -> maybe 0 (`diffUTCTime` now) (parseTimeM True defaultTimeLocale "%a, %d %b %Y %H:%M:%S GMT" value)
   in ceiling (1_000_000 * max 0 (min 30 seconds))
