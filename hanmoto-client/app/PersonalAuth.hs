-- | Native Shomei login using an operator's registered loopback callback.
module PersonalAuth (OAuthFailure (..), Tokens (..), login, refresh) where

import CliConfig (BrowserClient (..))
import Control.Concurrent.Async (race, waitCatch, withAsync)
import Control.Concurrent.MVar (newEmptyMVar, putMVar, readMVar)
import Control.Exception (Exception, IOException, bracket, bracketOnError, throwIO, try)
import Control.Monad (unless)
import Crypto.Hash (Digest, SHA256, hash)
import Crypto.Random (getRandomBytes)
import Data.Aeson (FromJSON (..), eitherDecodeStrict', withObject, (.:), (.:?))
import Data.Aeson.Types (parseMaybe)
import Data.ByteArray qualified as ByteArray
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64Url
import Data.IORef (atomicModifyIORef', newIORef)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Types (methodGet, renderSimpleQuery, status200, status400, status404, status409)
import Network.Socket qualified as Socket
import Network.URI (URI (..), URIAuth (..), parseURI)
import Network.Wai qualified as Wai
import Network.Wai.Handler.Warp qualified as Warp
import System.Exit (ExitCode (ExitSuccess))
import System.IO (hIsTerminalDevice, stdin)
import System.Info (os)
import System.Process qualified as Process
import System.Timeout (timeout)
import Text.Read (readMaybe)

data OAuthFailure = OAuthFailure !Text | LoginExpired
  deriving stock (Show)

instance Exception OAuthFailure

data Tokens = Tokens {access :: !Text, replacement :: !Text}

instance FromJSON Tokens where
  parseJSON = withObject "Shomei token response" $ \value -> do
    kind <- value .: "token_type"
    tokens <- Tokens <$> value .: "access_token" <*> value .: "refresh_token"
    unless (Text.toCaseFold kind == "bearer" && validAccess tokens.access && not (Text.null tokens.replacement)) $
      fail "Invalid bearer credentials"
    pure tokens
    where
      validAccess value = not (Text.null value) && Text.all (\c -> c > ' ' && c < '\DEL') value

data Discovery = Discovery !Text !Text !Text ![Text]

instance FromJSON Discovery where
  parseJSON = withObject "Shomei discovery" $ \value ->
    Discovery <$> value .: "issuer" <*> value .: "authorization_endpoint" <*> value .: "token_endpoint" <*> value .: "code_challenge_methods_supported"

login :: HTTP.Manager -> BrowserClient -> IO Tokens
login manager client = do
  interactive <- hIsTerminalDevice stdin
  unless interactive $
    throwIO (OAuthFailure "Personal sign-in requires an interactive terminal. For automation, supply --token-file.")
  let root = Text.dropWhileEnd (== '/') client.issuer
      authorize = root <> "/oauth/authorize"
      tokenEndpoint = root <> "/oauth/token"
  Discovery issuer authorization tokenUrl methods <- exchangeJson manager False (root <> "/.well-known/openid-configuration") []
  unless (issuer == client.issuer && authorization == authorize && tokenUrl == tokenEndpoint && "S256" `elem` methods) $
    throwIO (OAuthFailure "Shomei discovery did not match the configured issuer or support S256.")
  state <- Base64Url.encodeUnpadded <$> getRandomBytes 32
  verifier <- Base64Url.encodeUnpadded <$> getRandomBytes 32
  let challenge = Base64Url.encodeUnpadded (ByteArray.convert (hash verifier :: Digest SHA256) :: Bytes.ByteString)
      parameters =
        [ ("response_type", "code"),
          ("client_id", encodeUtf8 client.clientId),
          ("redirect_uri", encodeUtf8 client.redirectUri),
          ("scope", "openid"),
          ("state", state),
          ("code_challenge", challenge),
          ("code_challenge_method", "S256")
        ]
      location = authorization <> decodeUtf8 (renderSimpleQuery True parameters)
  code <- awaitCallback client state location
  exchangeJson
    manager
    True
    tokenEndpoint
    [ ("grant_type", "authorization_code"),
      ("client_id", encodeUtf8 client.clientId),
      ("redirect_uri", encodeUtf8 client.redirectUri),
      ("code", code),
      ("code_verifier", verifier)
    ]

refresh :: HTTP.Manager -> BrowserClient -> Text -> IO Tokens
refresh manager client credential =
  exchangeJson
    manager
    True
    (Text.dropWhileEnd (== '/') client.issuer <> "/oauth/token")
    [ ("grant_type", "refresh_token"),
      ("client_id", encodeUtf8 client.clientId),
      ("refresh_token", encodeUtf8 credential)
    ]

exchangeJson :: (FromJSON a) => HTTP.Manager -> Bool -> Text -> [(Bytes.ByteString, Bytes.ByteString)] -> IO a
exchangeJson manager post url fields = do
  result <- try @HTTP.HttpException $ timeout 15_000_000 $ do
    original <- HTTP.parseRequest (Text.unpack url)
    let request = if post then HTTP.urlEncodedBody fields original else original
        safeRequest = request {HTTP.redirectCount = 0, HTTP.checkResponse = \_ _ -> pure ()}
    HTTP.withResponse safeRequest manager $ \response -> do
      let readChunk total chunks = do
            chunk <- HTTP.brRead (HTTP.responseBody response)
            let size = total + Bytes.length chunk
            if Bytes.null chunk
              then pure (Bytes.concat (reverse chunks))
              else if size > 1_048_576 then throwIO unavailable else readChunk size (chunk : chunks)
      case HTTP.responseStatus response of
        status | status == status200 -> do
          bytes <- readChunk 0 []
          either (const (throwIO unavailable)) pure (eitherDecodeStrict' bytes)
        status | post && status == status400 -> do
          bytes <- readChunk 0 []
          let code = either (const Nothing) (parseMaybe (withObject "Shomei error" (.:? "error"))) (eitherDecodeStrict' bytes)
          case code of
            Just (Just ("invalid_grant" :: Text)) -> throwIO LoginExpired
            _ -> throwIO (OAuthFailure "Shomei rejected the public client or its registered callback.")
        _ -> throwIO unavailable
  either (const (throwIO unavailable)) (maybe (throwIO unavailable) pure) result
  where
    unavailable = OAuthFailure "Could not complete the Shomei request. Check the configured issuer and try again."

awaitCallback :: BrowserClient -> Bytes.ByteString -> Text -> IO Bytes.ByteString
awaitCallback client state location = do
  (host, port, path) <- case parseURI (Text.unpack client.redirectUri) of
    Just (URI "http:" (Just (URIAuth "" host (':' : portText))) path "" "")
      | Just number <- readMaybe @Int portText,
        number > 0,
        number <= 65535 ->
          pure (filter (`notElem` ("[]" :: String)) host, show number, encodeUtf8 (Text.pack path))
    _ -> throwIO (OAuthFailure "Configure the registered loopback callback.")
  bracket (listen host port) Socket.close $ \listener -> do
    received <- newEmptyMVar
    handled <- newIORef False
    let reply status body respond =
          respond (Wai.responseLBS status [("Cache-Control", "no-store"), ("Referrer-Policy", "no-referrer"), ("Content-Type", "text/plain; charset=utf-8")] body)
        callback request respond
          | Wai.requestMethod request /= methodGet || Wai.rawPathInfo request /= path =
              reply status404 "No callback is registered here." respond
          | query request "state" /= Just state =
              reply status400 "The sign-in state did not match." respond
          | otherwise = do
              first <- atomicModifyIORef' handled (\used -> (True, not used))
              if first
                then do
                  let result = case (query request "error", query request "code", query request "iss") of
                        (Nothing, Just code, Just issuer)
                          | not (Bytes.null code), Bytes.length code <= 4096, issuer == encodeUtf8 client.issuer -> Right code
                        _ -> Left (OAuthFailure "The callback was rejected or sign-in was cancelled.")
                  response <- case result of
                    Right _ -> reply status200 "Sign-in response received. Return to Hanmoto in your terminal." respond
                    Left _ -> reply status400 "Sign-in was cancelled or the response was invalid." respond
                  putMVar received result
                  pure response
                else reply status409 "Hanmoto already received a sign-in response." respond
    withAsync (Warp.runSettingsSocket Warp.defaultSettings listener callback) $ \worker -> do
      outcome <- timeout 180_000_000 $ do
        let callbackResult = race (waitCatch worker) (readMVar received)
        race (openBrowser location) callbackResult >>= \case
          Left () -> callbackResult
          Right result -> pure result
      case outcome of
        Just (Right result) -> either throwIO pure result
        _ -> throwIO (OAuthFailure "The sign-in callback did not complete. Run the command again.")
  where
    query request name = case [value | (key, value) <- Wai.queryString request, key == name] of
      [Just value] -> Just value
      _ -> Nothing

listen :: String -> String -> IO Socket.Socket
listen host port = do
  let hints = Socket.defaultHints {Socket.addrFlags = [Socket.AI_NUMERICHOST, Socket.AI_NUMERICSERV], Socket.addrSocketType = Socket.Stream}
      failure = OAuthFailure "Could not bind the registered loopback callback. Check whether its port is already in use."
  resolved <- try @IOException (Socket.getAddrInfo (Just hints) (Just host) (Just port))
  address <- case resolved of
    Right (first : _) -> pure first
    _ -> throwIO failure
  attempt <- try @IOException $
    bracketOnError (Socket.socket (Socket.addrFamily address) Socket.Stream Socket.defaultProtocol) Socket.close $ \listener -> do
      Socket.setSocketOption listener Socket.ReuseAddr 1
      Socket.bind listener (Socket.addrAddress address)
      Socket.listen listener 8
      pure listener
  either (const (throwIO failure)) pure attempt

openBrowser :: Text -> IO ()
openBrowser location = do
  executable <- case os of
    "darwin" -> pure "open"
    "linux" -> pure "xdg-open"
    _ -> throwIO (OAuthFailure "Personal sign-in needs a macOS or Linux desktop.")
  let command =
        (Process.proc executable [Text.unpack location])
          { Process.std_in = Process.NoStream,
            Process.std_out = Process.NoStream,
            Process.std_err = Process.NoStream
          }
      unavailable = OAuthFailure "Could not open your browser. Check your desktop's default browser."
  outcome <- try @IOException (Process.withCreateProcess command (\_ _ _ -> Process.waitForProcess))
  case outcome of
    Right ExitSuccess -> pure ()
    _ -> throwIO unavailable
