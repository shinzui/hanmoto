-- | Keyless Google credentials for a workload outside Google Cloud.
--
-- A platform that federates workload identity hands the process an
-- @external_account@ credential configuration and a short-lived identity token
-- in a file. The process exchanges that token at the Security Token Service
-- and then asks IAM Credentials for an access token of the one service account
-- it may act as. No key is stored anywhere.
--
-- Unkai 0.1.0.1 reads service account, user and token file credentials. This
-- module performs the exchange and feeds Unkai through a private token file
-- that it keeps fresh.
module Hanmoto.Publication.Storage.Federation
  ( ExternalAccount,
    FederationFailure (..),
    parseExternalAccount,
    exchangeToken,
    cloudPlatformScope,
    readOnlyStorageScope,
    newGcsEnvironment,
  )
where

import Control.Concurrent (forkIO, threadDelay)
import Control.Exception (IOException, SomeException, try)
import Control.Monad (void)
import Data.Aeson ((.:), (.:?), (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Types (Parser, parseMaybe)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Encoding
import Data.Time (UTCTime, addUTCTime, diffUTCTime, getCurrentTime)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Client.TLS (tlsManagerSettings)
import Network.HTTP.Types (hAuthorization, hContentType, statusCode)
import System.Directory (renameFile)
import System.Environment (lookupEnv)
import System.FilePath ((</>))
import System.IO.Temp (createTempDirectory, getCanonicalTemporaryDirectory)
import System.Posix.Files (ownerModes, setFileMode)
import Unkai qualified

-- | A file-sourced @external_account@ credential configuration.
data ExternalAccount = ExternalAccount
  { audience :: !Text,
    subjectTokenType :: !Text,
    tokenUrl :: !Text,
    impersonationUrl :: !(Maybe Text),
    subjectTokenFile :: !FilePath
  }

data FederationFailure
  = SubjectTokenUnreadable
  | TokenExchangeRefused !Int
  | ImpersonationRefused !Int
  | FederationUnavailable
  deriving stock (Eq, Show)

cloudPlatformScope, readOnlyStorageScope :: Text
cloudPlatformScope = "https://www.googleapis.com/auth/cloud-platform"
readOnlyStorageScope = "https://www.googleapis.com/auth/devstorage.read_only"

-- | Recognize a credential configuration whose subject token is plain text in
-- a file. Any other document, including other credential types, is 'Nothing'.
parseExternalAccount :: ByteString -> Maybe ExternalAccount
parseExternalAccount document = Json.decodeStrict' document >>= parseMaybe configuration
  where
    configuration :: Json.Value -> Parser ExternalAccount
    configuration = Json.withObject "credential configuration" $ \fields -> do
      kind <- fields .: "type"
      source <- fields .: "credential_source"
      format <- source .:? "format"
      encoding <- maybe (pure "text") (.: "type") format
      if kind == ("external_account" :: Text) && encoding == ("text" :: Text)
        then
          ExternalAccount
            <$> fields .: "audience"
            <*> fields .: "subject_token_type"
            <*> fields .: "token_url"
            <*> fields .:? "service_account_impersonation_url"
            <*> source .: "file"
        else fail "unsupported credential configuration"

-- | Exchange the current subject token for an access token with the given
-- scopes, and report when that token expires.
exchangeToken :: Http.Manager -> ExternalAccount -> [Text] -> IO (Either FederationFailure (Text, UTCTime))
exchangeToken manager account scopes = guarded $ do
  subject <- try (Bytes.readFile account.subjectTokenFile)
  case subject of
    Left (_ :: IOException) -> pure (Left SubjectTokenUnreadable)
    Right token -> do
      now <- getCurrentTime
      template <- Http.parseRequest (Text.unpack account.tokenUrl)
      -- The federated token only has to reach IAM when an account is impersonated.
      let federatedScopes = maybe scopes (const [cloudPlatformScope]) account.impersonationUrl
          form =
            Http.urlEncodedBody
              [ ("grant_type", "urn:ietf:params:oauth:grant-type:token-exchange"),
                ("audience", Encoding.encodeUtf8 account.audience),
                ("scope", Encoding.encodeUtf8 (Text.unwords federatedScopes)),
                ("requested_token_type", "urn:ietf:params:oauth:token-type:access_token"),
                ("subject_token_type", Encoding.encodeUtf8 account.subjectTokenType),
                ("subject_token", Encoding.encodeUtf8 (Text.strip (Encoding.decodeUtf8Lenient token)))
              ]
              template {Http.responseTimeout = timeout}
      exchanged <- Http.httpLbs form manager
      case (statusCode (Http.responseStatus exchanged), decode federated (Http.responseBody exchanged)) of
        (200, Just (access, lifetime)) -> case account.impersonationUrl of
          Nothing -> pure (Right (access, addUTCTime (fromIntegral (lifetime :: Int)) now))
          Just url -> impersonate url access
        (200, Nothing) -> pure (Left FederationUnavailable)
        (code, _) -> pure (Left (TokenExchangeRefused code))
  where
    timeout = Http.responseTimeoutMicro 10_000_000
    guarded action =
      either (\(_ :: Http.HttpException) -> Left FederationUnavailable) id <$> try action
    impersonate url access = do
      template <- Http.parseRequest (Text.unpack url)
      response <-
        Http.httpLbs
          template
            { Http.method = "POST",
              Http.requestHeaders =
                [ (hAuthorization, "Bearer " <> Encoding.encodeUtf8 access),
                  (hContentType, "application/json")
                ],
              Http.requestBody = Http.RequestBodyLBS (Json.encode (Json.object ["scope" .= scopes, "lifetime" .= ("3600s" :: Text)])),
              Http.responseTimeout = timeout
            }
          manager
      pure $ case (statusCode (Http.responseStatus response), decode impersonated (Http.responseBody response)) of
        (200, Just result) -> Right result
        (200, Nothing) -> Left FederationUnavailable
        (code, _) -> Left (ImpersonationRefused code)
    decode :: (Json.Object -> Parser a) -> Lazy.ByteString -> Maybe a
    decode parser body = Json.decode body >>= parseMaybe (Json.withObject "token response" parser)
    federated fields = (,) <$> fields .: "access_token" <*> fields .: "expires_in"
    impersonated fields = (,) <$> fields .: "accessToken" <*> fields .: "expireTime"

-- | Build the SDK environment from Application Default Credentials. When
-- @GOOGLE_APPLICATION_CREDENTIALS@ names an @external_account@ configuration,
-- obtain tokens with the given scopes through 'exchangeToken'. Otherwise let
-- the SDK discover its own credentials.
newGcsEnvironment :: forall scopes. (Unkai.KnownScopes scopes) => [Text] -> IO (Unkai.Env scopes)
newGcsEnvironment scopes = do
  configured <- lookupEnv "GOOGLE_APPLICATION_CREDENTIALS"
  document <- maybe (pure Nothing) (fmap (either (\(_ :: IOException) -> Nothing) Just) . try . Bytes.readFile) configured
  case document >>= parseExternalAccount of
    Nothing -> Unkai.newEnv
    Just account -> do
      manager <- Http.newManager tlsManagerSettings
      directory <- getCanonicalTemporaryDirectory >>= (`createTempDirectory` "hanmoto-google-token")
      setFileMode directory ownerModes
      let path = directory </> "access-token"
          publish token = do
            Bytes.writeFile (path <> ".next") (Encoding.encodeUtf8 token)
            renameFile (path <> ".next") path
      first <- exchangeToken manager account scopes
      expiry <- case first of
        Left failure -> fail ("Could not obtain federated Google credentials: " <> show failure)
        Right (token, expiry) -> publish token >> pure expiry
      void (forkIO (refresh manager account publish expiry))
      Unkai.newEnvWith (Unkai.FromTokenFile path) (\_ _ -> pure ()) manager
  where
    -- The SDK rereads the file every minute. Replace the token ten minutes
    -- before it expires and retry a failed exchange every fifteen seconds.
    refresh manager account publish = go
      where
        go expiry = do
          now <- getCurrentTime
          let wait = max 15 (min 3_000 (floor (diffUTCTime expiry now) - 600)) :: Int
          threadDelay (wait * 1_000_000)
          retry
        retry = forever' $ do
          result <- try (exchangeToken manager account scopes)
          case result of
            Right (Right (token, expiry)) -> do
              published <- try (publish token)
              pure (either (\(_ :: IOException) -> Nothing) (const (Just expiry)) published)
            Right (Left _) -> pure Nothing
            Left (_ :: SomeException) -> pure Nothing
        forever' attempt = attempt >>= maybe (threadDelay 15_000_000 >> forever' attempt) go
