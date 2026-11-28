module Hanmoto.Server.BrowserSession
  ( BrowserConfig (..),
    BrowserKey,
    browserKey,
    BrowserSession,
    newBrowserSession,
    browserRoutes,
    memberPage,
    pruneBrowserSessions,
    signInLocation,
  )
where

import Control.Concurrent (threadDelay)
import Control.Monad (forever, guard, void)
import Crypto.Cipher.AES (AES256)
import Crypto.Cipher.Types
import Crypto.Error (CryptoFailable (..), maybeCryptoError)
import Crypto.Hash (Digest, SHA256, hash)
import Crypto.Random (getRandomBytes)
import Data.Aeson
import Data.Aeson.Types (Parser, parseMaybe)
import Data.ByteArray qualified as ByteArray
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64 qualified as Base64
import Data.ByteString.Base64.URL qualified as Base64Url
import Data.ByteString.Builder (toLazyByteString)
import Data.ByteString.Char8 qualified as Ascii
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, decodeUtf8', encodeUtf8)
import Data.Time (NominalDiffTime, UTCTime, addUTCTime, getCurrentTime)
import Effectful (Eff)
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Publication.Identity (parseRevisionId)
import Hanmoto.Server.Authority (AuthorityFailure (..))
import Hanmoto.Server.BrowserSessionStore qualified as Store
import Hanmoto.Server.Management (DatabaseEffects, Management (..))
import Hanmoto.Server.Problem (problemResponse)
import Hanmoto.Server.ProviderHttp (postOAuth)
import Hanmoto.Server.Shomei (Session (..))
import Hasql.Connection.Settings qualified as Settings
import Kiroku.Store.Error (StoreError)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types
import Network.Wai

newtype BrowserKey = BrowserKey AES256

browserKey :: Text -> Either Text BrowserKey
browserKey raw =
  case Base64.decode (encodeUtf8 raw) >>= initKey of
    Right key -> Right key
    Left _ -> Left "Expected a base64-encoded 32-byte browser session key"
  where
    initKey bytes = case cipherInit bytes of
      CryptoPassed cipher -> Right (BrowserKey cipher)
      CryptoFailed _ -> Left "Invalid AES-256 key"

data BrowserConfig = BrowserConfig
  { viewerOrigin :: !Text,
    issuer :: !Text,
    clientId :: !Text,
    clientSecret :: !Text,
    key :: !BrowserKey
  }

data BrowserSession = BrowserSession
  { config :: !BrowserConfig,
    viewerHost :: !ByteString,
    manager :: !Http.Manager,
    endpoint :: !Http.Request,
    database :: !Settings.Settings,
    authenticate :: !(Text -> IO (Either AuthorityFailure Session))
  }

newBrowserSession ::
  BrowserConfig ->
  Http.Manager ->
  Settings.Settings ->
  (Text -> IO (Either AuthorityFailure Session)) ->
  IO BrowserSession
newBrowserSession config manager database authenticate = do
  viewer <- Http.parseRequest (Text.unpack config.viewerOrigin)
  issuer <- Http.parseRequest (Text.unpack config.issuer)
  let host = Http.host viewer <> if Http.port viewer == 443 then "" else ":" <> Ascii.pack (show (Http.port viewer))
      credential = urlEncode True . encodeUtf8
      endpoint = Http.applyBasicAuth (credential config.clientId) (credential config.clientSecret) issuer
  pure (BrowserSession config (Ascii.map toLowerAscii host) manager endpoint database authenticate)

runDatabase :: Management -> Eff DatabaseEffects a -> IO (Either StoreError a)
runDatabase Management {database} = database

pruneBrowserSessions :: Management -> IO ()
pruneBrowserSessions management = forever $ do
  void ((runDatabase management) Store.pruneSessions)
  threadDelay 60_000_000

data Tokens = Tokens {access :: !Text, refresh :: !Text}

instance ToJSON Tokens where
  toJSON tokens = object ["access" .= tokens.access, "refresh" .= tokens.refresh]

instance FromJSON Tokens where
  parseJSON = withObject "session credentials" $ \o -> Tokens <$> o .: "access" <*> o .: "refresh"

browserRoutes :: BrowserSession -> Management -> Middleware
browserRoutes browser management application request respond =
  case pathInfo request of
    ["auth", "login"] | onViewer && method == methodGet -> startLogin browser management request >>= send
    ["auth", "callback"] | onViewer && method == methodGet -> finishLogin browser management request >>= send
    ["auth", "signed-out"]
      | onViewer && method == methodGet ->
          send (messagePage status200 "You signed out of Hanmoto." (signInLocation "/") "Sign in with Labs")
    ["auth", "logout"] | onViewer && method == methodPost -> logout >>= send
    "app" : "api" : "v1" : route
      | onViewer && allowedRoute method route ->
          if method /= methodGet && not sameOrigin
            then send originDenied
            else
              browserCredential browser management request >>= \case
                Left failure -> send (authProblem failure)
                Right access -> application (nativeRequest route access) (send . mapResponseHeaders (filter ((/= "WWW-Authenticate") . fst)))
    "auth" : _ -> send missing
    "app" : _ -> send missing
    _ -> application request respond
  where
    method = requestMethod request
    onViewer = isViewerHost browser request
    sameOrigin = [value | (name, value) <- requestHeaders request, name == "Origin"] == [encodeUtf8 browser.config.viewerOrigin]
    send = respond . mapResponseHeaders (\headers -> privateHeaders <> filter (\(name, _) -> name /= hCacheControl && name /= "Referrer-Policy") headers)
    missing = problemResponse Problems.notFound "The requested route does not exist" []
    originDenied = problemResponse Problems.corsOriginDenied "Use the Hanmoto viewer origin" []
    logout
      | not sameOrigin = pure originDenied
      | otherwise = do
          result <- traverse ((runDatabase management) . Store.removeSession . digestText) (cookie sessionCookie request)
          pure $ case result of
            Just (Left _) -> authProblem Busy
            _ -> responseLBS status204 [(hSetCookie, expire sessionCookie)] ""
    nativeRequest route access =
      request
        { pathInfo = "v1" : route,
          rawPathInfo = Lazy.toStrict (toLazyByteString (encodePathSegments ("v1" : route))),
          requestHeaders =
            (hAuthorization, "Bearer " <> encodeUtf8 access)
              : filter (\(name, _) -> name /= hAuthorization && name /= "X-En-Biscuit" && name /= hCookie) (requestHeaders request)
        }

isViewerHost :: BrowserSession -> Request -> Bool
isViewerHost browser request =
  (Ascii.map toLowerAscii <$> requestHeaderHost request) == Just browser.viewerHost

-- Only the canonical viewer origin can show the member shell.
memberPage :: BrowserSession -> Management -> Middleware
memberPage browser management application request respond
  | not (isViewerHost browser request) =
      send (problemResponse Problems.notFound "The requested route does not exist" [])
  | requestMethod request `notElem` [methodGet, methodHead] = application request respond
  | Right query <- decodeUtf8' (rawQueryString request),
    Just destination <- localDestination ("/" <> Text.intercalate "/" (pathInfo request) <> query) =
      browserCredential browser management request >>= \case
        Right _ -> application request respond
        Left SignedOut -> send (redirect (signInLocation destination) [])
        Left Busy -> send (messagePage status503 unavailable (encodeUtf8 destination) "Retry")
  | otherwise = application request respond
  where
    send = respond . mapResponseHeaders (privateHeaders <>)

allowedRoute :: Method -> [Text] -> Bool
allowedRoute method route = case (method, route) of
  ("GET", ["session"]) -> True
  ("GET", ["publications"]) -> True
  ("GET", ["publications", _, "labels"]) -> True
  ("GET", ["publications", _, "revisions"]) -> True
  ("PUT", ["publications", _]) -> True
  ("POST", ["publications", _, "uploads"]) -> True
  ("PUT", ["publications", _, "uploads", _, _]) -> True
  ("POST", ["publications", _, "publish"]) -> True
  ("GET", ["publications", _, "shares"]) -> True
  ("POST", ["publications", _, "shares"]) -> True
  ("DELETE", ["publications", _, "shares", _]) -> True
  ("GET", ["publications", _]) -> True
  ("GET", ["publications", _, "current"]) -> True
  ("GET", ["publications", _, "revisions", _]) -> True
  ("POST", ["publications", _, "revisions", _, "view-grant"]) -> True
  _ -> False

startLogin :: BrowserSession -> Management -> Request -> IO Response
startLogin browser management request =
  case queryField "return" request of
    Nothing -> begin "/"
    Just raw -> case decodeUtf8' raw >>= pure . localDestination of
      Right (Just destination) -> begin destination
      _ -> pure (loginPage status400 "This return link is unavailable." "/")
  where
    begin destination = do
      state <- randomToken
      binder <- randomToken
      verifier <- randomToken
      saved <- (runDatabase management) (Store.saveLogin (digestText state) (digestText binder) destination (decodeUtf8 verifier))
      pure $ case saved of
        Left _ -> loginPage status503 unavailable destination
        Right () ->
          redirect
            ( encodeUtf8 browser.config.issuer
                <> "/oauth/authorize"
                <> renderSimpleQuery
                  True
                  [ ("response_type", "code"),
                    ("client_id", encodeUtf8 browser.config.clientId),
                    ("redirect_uri", callback browser),
                    ("scope", "openid"),
                    ("state", state),
                    ("code_challenge", Base64Url.encodeUnpadded (digest verifier)),
                    ("code_challenge_method", "S256")
                  ]
            )
            [(hSetCookie, setCookie loginCookie binder 900)]

finishLogin :: BrowserSession -> Management -> Request -> IO Response
finishLogin browser management request = case (queryField "state" request >>= validToken, cookie loginCookie request) of
  (Just state, Just binder) ->
    (runDatabase management) (Store.takeLogin (digestText state) (digestText binder)) >>= \case
      Left _ -> pure (loginPage status503 unavailable "/")
      Right Nothing -> pure invalidLogin
      Right (Just login) ->
        case (queryField "code" request, queryField "iss" request) of
          (Just code, Just issuer)
            | login.active && issuer == encodeUtf8 browser.config.issuer && Bytes.length code <= 1024 ->
                complete login code
          _ -> pure (retryLogin status400 "Sign-in expired or was cancelled." login.destination)
  _ -> pure invalidLogin
  where
    complete login code =
      exchange
        browser
        [ ("grant_type", "authorization_code"),
          ("code", code),
          ("redirect_uri", callback browser),
          ("code_verifier", encodeUtf8 login.verifier)
        ]
        >>= \case
          Left Busy -> pure (retryLogin status503 unavailable login.destination)
          Left SignedOut -> pure (retryLogin status400 "Sign-in expired or was cancelled." login.destination)
          Right (tokens, expires) ->
            browser.authenticate tokens.access >>= \case
              Right (MemberSession _) -> establish login.destination tokens expires
              Left AuthorityUnavailable -> pure (retryLogin status503 unavailable login.destination)
              _ -> pure (retryLogin status400 "Sign in with your Labs account." login.destination)
    establish destination tokens expires = do
      identifier <- randomToken
      let key = digestText identifier
          previous = digestText <$> cookie sessionCookie request
      stored <- seal browser key tokens expires
      result <- (runDatabase management) (Store.saveSession previous key stored)
      pure $ case result of
        Left _ -> retryLogin status503 unavailable destination
        Right () -> redirect (encodeUtf8 destination) [(hSetCookie, setCookie sessionCookie identifier 43200), (hSetCookie, expire loginCookie)]
    invalidLogin = loginPage status400 "This sign-in link has expired. Start again from Hanmoto." "/"

data AuthProblem = SignedOut | Busy

authProblem :: AuthProblem -> Response
authProblem = \case
  SignedOut -> problemResponse Problems.invalidCredentials "Sign in with Labs to continue" []
  Busy -> problemResponse Problems.authorizationUnavailable unavailable []

unavailable :: Text
unavailable = "Sign-in is temporarily unavailable. Try again."

browserCredential :: BrowserSession -> Management -> Request -> IO (Either AuthProblem Text)
browserCredential browser management request = case cookie sessionCookie request of
  Nothing -> pure (Left SignedOut)
  Just identifier -> do
    let key = digestText identifier
    (runDatabase management) (Store.readSession key) >>= \case
      Left _ -> pure (Left Busy)
      Right Nothing -> pure (Left SignedOut)
      Right (Just stored) -> do
        now <- getCurrentTime
        if now < stored.accessUntil
          then pure (accessFrom key stored)
          else do
            refreshed <- Store.refreshSession browser.database key (renew key)
            pure $ case refreshed of
              Left () -> Left Busy
              Right Nothing -> Left SignedOut
              Right (Just next) -> accessFrom key next
  where
    accessFrom key stored = maybe (Left SignedOut) (Right . (.access)) (unseal browser key stored)
    renew key stored = do
      now <- getCurrentTime
      if now < stored.accessUntil
        then pure (Right (Just stored))
        else case unseal browser key stored of
          Nothing -> pure (Right Nothing)
          Just tokens ->
            exchange browser [("grant_type", "refresh_token"), ("refresh_token", encodeUtf8 tokens.refresh)] >>= \case
              Left Busy -> pure (Left ())
              Left SignedOut -> pure (Right Nothing)
              Right (next, expires) -> Right . Just <$> seal browser key next expires

exchange :: BrowserSession -> [(ByteString, ByteString)] -> IO (Either AuthProblem (Tokens, UTCTime))
exchange browser fields = do
  started <- getCurrentTime
  result <- postOAuth browser.manager browser.endpoint (Http.RequestBodyBS (renderSimpleQuery False fields))
  pure $ case result of
    Right (status, body)
      | status == status200,
        Just (tokens, seconds) <- parseMaybe tokenReply body ->
          Right (tokens, addUTCTime (max 0 (seconds - 1)) started)
      | status == status400,
        Just ("invalid_grant" :: Text) <- parseMaybe (withObject "OAuth error" (.: "error")) body ->
          Left SignedOut
    _ -> Left Busy
  where
    tokenReply = withObject "OAuth token reply" $ \o -> do
      kind <- o .: "token_type"
      access <- o .: "access_token"
      refresh <- o .: "refresh_token"
      seconds <- o .: "expires_in" :: Parser Int
      guard (kind == ("Bearer" :: Text) && seconds > 0 && not (Text.null access || Text.null refresh))
      pure (Tokens access refresh, fromIntegral seconds :: NominalDiffTime)

seal :: BrowserSession -> Text -> Tokens -> UTCTime -> IO Store.StoredSession
seal browser key tokens expires = do
  nonce <- getRandomBytes 12
  case sessionCipher browser.config.key nonce of
    Nothing -> fail "Unable to initialize session encryption"
    Just cipher -> do
      let (tag, body) = aeadSimpleEncrypt cipher (encodeUtf8 key) (Lazy.toStrict (encode tokens)) 16
      pure (Store.StoredSession ("\1" <> nonce <> ByteArray.convert (unAuthTag tag) <> body) expires)

unseal :: BrowserSession -> Text -> Store.StoredSession -> Maybe Tokens
unseal browser key stored = do
  (version, envelope) <- Bytes.uncons stored.credentials
  guard (version == 1 && Bytes.length envelope > 28)
  let (nonce, remainder) = Bytes.splitAt 12 envelope
      (tag, body) = Bytes.splitAt 16 remainder
  cipher <- sessionCipher browser.config.key nonce
  plain <- aeadSimpleDecrypt cipher (encodeUtf8 key) body (AuthTag (ByteArray.convert tag))
  decodeStrict' plain

sessionCipher :: BrowserKey -> ByteString -> Maybe (AEAD AES256)
sessionCipher (BrowserKey cipher) = maybeCryptoError . aeadInit AEAD_GCM cipher

callback :: BrowserSession -> ByteString
callback browser = encodeUtf8 browser.config.viewerOrigin <> "/auth/callback"

signInLocation :: Text -> ByteString
signInLocation destination = "/auth/login" <> renderSimpleQuery True [("return", encodeUtf8 destination)]

localDestination :: Text -> Maybe Text
localDestination destination = do
  let (path, query) = Text.breakOn "?" destination
  case Text.splitOn "/" path of
    ["", ""] -> pure ()
    ["", "publications", publication] -> publicId publication
    ["", "publications", publication, "revisions", revision] ->
      publicId publication >> either (const Nothing) (const (Just ())) (parseRevisionId revision)
    ["", "manage", "publications", publication] -> publicId publication
    ["", "manage", "new"] -> pure ()
    _ -> Nothing
  let keep (name, value) =
        (name == "q" && maybe False ((<= 512) . Bytes.length) value)
          || (name == "publish" && value == Just "1")
      parameters = filter keep (parseQuery (encodeUtf8 query))
  pure (path <> decodeUtf8 (renderQuery True parameters))
  where
    publicId raw = either (const Nothing) (const (Just ())) (KindID.parseText @"pub" raw)

queryField :: ByteString -> Request -> Maybe ByteString
queryField key request = case [value | (name, value) <- queryString request, name == key] of
  [Just value] -> Just value
  _ -> Nothing

sessionCookie, loginCookie :: ByteString
sessionCookie = "__Host-hanmoto"
loginCookie = "__Host-hanmoto-login"

cookie :: ByteString -> Request -> Maybe ByteString
cookie key request = case values of
  [value] -> validToken value
  _ -> Nothing
  where
    values =
      [ Bytes.drop 1 value
      | (header, cookies) <- requestHeaders request,
        header == hCookie,
        pair <- Ascii.split ';' cookies,
        let (name, value) = Ascii.break (== '=') (Ascii.dropWhile (== ' ') pair),
        name == key
      ]

validToken :: ByteString -> Maybe ByteString
validToken token = token <$ guard (Bytes.length token == 43 && Ascii.all base64Url token)
  where
    base64Url c = isAsciiLower c || isAsciiUpper c || isDigit c || c == '-' || c == '_'

randomToken :: IO ByteString
randomToken = Base64Url.encodeUnpadded <$> getRandomBytes 32

digest :: ByteString -> ByteString
digest = ByteArray.convert . (hash :: ByteString -> Digest SHA256)

digestText :: ByteString -> Text
digestText = decodeUtf8 . Base64Url.encodeUnpadded . digest

toLowerAscii :: Char -> Char
toLowerAscii c
  | isAsciiUpper c = toEnum (fromEnum c + 32)
  | otherwise = c

setCookie :: ByteString -> ByteString -> Int -> ByteString
setCookie key value age = key <> "=" <> value <> "; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=" <> Ascii.pack (show age)

expire :: ByteString -> ByteString
expire key = setCookie key "" 0

redirect :: ByteString -> ResponseHeaders -> Response
redirect destination headers = responseLBS status303 ((hLocation, destination) : headers) ""

privateHeaders :: ResponseHeaders
privateHeaders = [(hCacheControl, "private, no-store"), ("Referrer-Policy", "no-referrer")]

loginPage :: Status -> Text -> Text -> Response
loginPage status message destination =
  messagePage status message (signInLocation destination) "Try signing in again"

messagePage :: Status -> Text -> ByteString -> ByteString -> Response
messagePage status message link label =
  responseLBS
    status
    [ (hContentType, "text/html; charset=utf-8"),
      ("Content-Security-Policy", "default-src 'none'; base-uri 'none'; frame-ancestors 'none'"),
      ("X-Content-Type-Options", "nosniff")
    ]
    ( Lazy.fromStrict $
        "<!doctype html><html lang=en><meta charset=utf-8><title>Hanmoto sign-in</title>"
          <> "<main><h1>Hanmoto sign-in</h1><p>"
          <> encodeUtf8 message
          <> "</p><a href=\""
          <> link
          <> "\">"
          <> label
          <> "</a></main></html>"
    )

retryLogin :: Status -> Text -> Text -> Response
retryLogin status message destination =
  mapResponseHeaders ((hSetCookie, expire loginCookie) :) (loginPage status message destination)
