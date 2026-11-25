module Main (main) where

import Data.Aeson (eitherDecodeStrict')
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Time (getCurrentTime)
import Hanmoto.Gateway
import Hanmoto.Publication.Grant
import Hanmoto.Publication.Storage.Filesystem (filesystemReader)
import Hanmoto.Publication.Storage.Gcs (GcsReadEnvironment, gcsReader)
import Network.Wai.Handler.Warp qualified as Warp
import Settei
import Settei.Env
import System.Environment (getEnvironment)
import Text.Read (readMaybe)
import Unkai qualified

data Configuration = Configuration
  { domain :: !Text,
    origins :: !Text,
    keyFile :: !Text,
    localRoot :: !(Maybe Text),
    bucket :: !(Maybe Text),
    port :: !Int,
    cacheSeconds :: !Int
  }

main :: IO ()
main = do
  environment <- getEnvironment
  let snapshot = envSnapshot [(Text.pack name, Text.pack value) | (name, value) <- environment]
  declarations <-
    either (fail . Text.unpack . renderEnvErrorsText) pure $
      bindings
        [ binding (EnvName "HANMOTO_CONTENT_DOMAIN") (gatewayKey "content-domain"),
          binding (EnvName "HANMOTO_SHELL_ORIGINS") (gatewayKey "shell-origins"),
          binding (EnvName "HANMOTO_VIEW_VERIFY_KEYS_FILE") (gatewayKey "verification-keys-file"),
          binding (EnvName "HANMOTO_GATEWAY_FS_ROOT") (gatewayKey "filesystem-root"),
          binding (EnvName "HANMOTO_GATEWAY_BUCKET") (gatewayKey "gcs-bucket"),
          binding (EnvName "HANMOTO_GATEWAY_PORT") (gatewayKey "port"),
          binding (EnvName "HANMOTO_GATEWAY_CACHE_SECONDS") (gatewayKey "cache-seconds")
        ]
  let resolved = resolve (ResolveOptions RejectUnknownKeys) [environmentSource declarations snapshot] configuration
  settings <- either (const (fail "Invalid or missing gateway configuration")) pure resolved.answer
  suffix <- maybe (fail "Invalid gateway content domain") pure (contentDomain settings.domain)
  shells <- maybe (fail "Invalid gateway shell origin") pure (traverse shellOrigin (Text.splitOn "," settings.origins))
  keyDocument <- Bytes.readFile (Text.unpack settings.keyFile)
  encodings <- either (const (fail "Invalid public verification key document")) pure (eitherDecodeStrict' @[(Text, Text)] keyDocument)
  keys <-
    either (const (fail "Invalid public verification key encoding")) pure $
      traverse (\(identifier, value) -> (identifier,) <$> Base64.decodeUnpadded (encodeUtf8 value)) encodings
  verifiers <- either (const (fail "Invalid gateway verification keys")) pure (newVerifiers keys)
  reader <- case (settings.localRoot, settings.bucket) of
    (Just root, Nothing) -> pure (filesystemReader (Text.unpack root))
    (Nothing, Just bucket) -> do
      credentials <- Unkai.newEnv :: IO GcsReadEnvironment
      pure (gcsReader credentials bucket)
    _ -> fail "Choose exactly one gateway storage backend"
  application <- mkGateway (GatewaySettings suffix verifiers reader shells getCurrentTime settings.cacheSeconds 512 1_000_000)
  Warp.run settings.port application

configuration :: Config Configuration
configuration =
  Configuration
    <$> required (plain "content-domain" "Dedicated content domain")
    <*> required (plain "shell-origins" "Comma-separated HTTPS shell origins")
    <*> required (plain "verification-keys-file" "JSON array of key identifiers and base64url public keys")
    <*> optional (plain "filesystem-root" "Local publication storage root")
    <*> optional (plain "gcs-bucket" "Private GCS bucket")
    <*> integer "port" "Listen port" 1 65_535 8081
    <*> integer "cache-seconds" "Manifest freshness in seconds" 0 30 30
  where
    plain name description = publicShowSetting (gatewayKey name) description (parsedDecoder description nonempty)
    nonempty value
      | Text.null (Text.strip value) = Left "Expected nonempty text"
      | otherwise = Right value
    integer name description lower upper def =
      withDefault
        (publicShowSetting (gatewayKey name) description (parsedDecoder description (bounded lower upper)))
        (constantDefault (RuleName name) description def)
    bounded lower upper value = case readMaybe (Text.unpack value) of
      Just number | number >= lower && number <= upper -> Right number
      _ -> Left "Expected an integer within the allowed range"

gatewayKey :: Text -> Key
gatewayKey = either (error . show) id . parseKey
