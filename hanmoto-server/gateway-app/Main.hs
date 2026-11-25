module Main (main) where

import Data.Aeson (eitherDecodeStrict')
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.List.NonEmpty (NonEmpty)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Text.IO qualified as TextIO
import Data.Time (getCurrentTime)
import Hanmoto.Gateway
import Hanmoto.Publication.Grant
import Hanmoto.Publication.Storage.Filesystem (filesystemReader)
import Hanmoto.Publication.Storage.Gcs (GcsReadEnvironment, gcsReader)
import Network.Wai.Handler.Warp qualified as Warp
import Options.Applicative (execParser, fullDesc, helper, info, progDesc, (<**>))
import Settei
import Settei.Env
import Settei.Optparse
import System.Environment (getEnvironment)
import System.Exit (ExitCode (ExitFailure), exitWith)
import System.IO (stderr)
import Text.Read (readMaybe)
import Unkai qualified

data Configuration = Configuration
  { domain :: !ContentDomain,
    origins :: ![ShellOrigin],
    keyFile :: !Text,
    localRoot :: !(Maybe Text),
    bucket :: !(Maybe Text),
    port :: !Int,
    cacheSeconds :: !Int
  }

main :: IO ()
main = do
  mode <- execParser (info (diagnosticModeOptions <**> helper) (fullDesc <> progDesc "Serve isolated Hanmoto content"))
  declarations <- either (reject . renderEnvErrorsText) pure environmentBindings
  let contract = deploymentContract (ContractInputs (inputBindings declarations) [] Nothing) configuration
  case prepareDiagnostic mode (describe configuration) (Just contract) of
    DiagnosticRejected problem -> reject problem
    DiagnosticRendered output -> TextIO.putStr output
    DiagnosticNeedsRuntime runtime -> do
      environment <- getEnvironment
      let snapshot = envSnapshot [(Text.pack name, Text.pack value) | (name, value) <- environment]
          resolved = resolve (ResolveOptions RejectUnknownKeys) [environmentSource declarations snapshot] configuration
      case resolutionDiagnostic runtime resolved of
        DiagnosticFailure problem -> reject problem
        DiagnosticOutput output -> do
          settings <- either (reject . renderErrorsText) pure resolved.answer
          _ <- requiredStorage settings
          TextIO.putStr output
        DiagnosticContinue settings -> serve settings

environmentBindings :: Either (NonEmpty EnvError) Bindings
environmentBindings =
  bindings
    [ binding (EnvName "HANMOTO_CONTENT_DOMAIN") (gatewayKey "content-domain"),
      binding (EnvName "HANMOTO_SHELL_ORIGINS") (gatewayKey "shell-origins"),
      binding (EnvName "HANMOTO_VIEW_VERIFY_KEYS_FILE") (gatewayKey "verification-keys-file"),
      binding (EnvName "HANMOTO_GATEWAY_FS_ROOT") (gatewayKey "filesystem-root"),
      binding (EnvName "HANMOTO_GATEWAY_BUCKET") (gatewayKey "gcs-bucket"),
      binding (EnvName "HANMOTO_GATEWAY_PORT") (gatewayKey "port"),
      binding (EnvName "HANMOTO_GATEWAY_CACHE_SECONDS") (gatewayKey "cache-seconds")
    ]

reject :: Text -> IO a
reject message = TextIO.hPutStrLn stderr message >> exitWith (ExitFailure 4)

requiredStorage :: Configuration -> IO (Either Text Text)
requiredStorage settings = case (settings.localRoot, settings.bucket) of
  (Just root, Nothing) -> pure (Left root)
  (Nothing, Just bucket) -> pure (Right bucket)
  _ -> reject "Choose exactly one gateway storage backend"

serve :: Configuration -> IO ()
serve settings = do
  storage <- requiredStorage settings
  keyDocument <- Bytes.readFile (Text.unpack settings.keyFile)
  encodings <- either (const (fail "Invalid public verification key document")) pure (eitherDecodeStrict' @[(Text, Text)] keyDocument)
  keys <-
    either (const (fail "Invalid public verification key encoding")) pure $
      traverse (\(identifier, value) -> (identifier,) <$> Base64.decodeUnpadded (encodeUtf8 value)) encodings
  verifiers <- either (const (fail "Invalid gateway verification keys")) pure (newVerifiers keys)
  reader <- case storage of
    Left root -> pure (filesystemReader (Text.unpack root))
    Right bucket -> do
      credentials <- Unkai.newEnv :: IO GcsReadEnvironment
      pure (gcsReader credentials bucket)
  application <- mkGateway (GatewaySettings settings.domain verifiers reader settings.origins getCurrentTime settings.cacheSeconds 512 1_000_000)
  Warp.run settings.port application

configuration :: Config Configuration
configuration =
  Configuration
    <$> required
      (publicSetting (gatewayKey "content-domain") "Dedicated content domain" (parsedDecoder "content DNS suffix" decodeDomain))
    <*> required
      (publicSetting (gatewayKey "shell-origins") "Comma-separated HTTPS shell origins" (parsedDecoder "HTTPS shell origins" decodeOrigins))
    <*> required (plain "verification-keys-file" "JSON array of key identifiers and base64url public keys")
    <*> optional (plain "filesystem-root" "Local publication storage root")
    <*> optional (plain "gcs-bucket" "Private GCS bucket")
    <*> integer "port" "Listen port" 1 65_535 8081
    <*> integer "cache-seconds" "Manifest freshness in seconds" 0 30 30
  where
    decodeDomain = maybe (Left "Invalid gateway content domain") Right . contentDomain
    decodeOrigins = maybe (Left "Invalid gateway shell origin") Right . traverse (shellOrigin . Text.strip) . Text.splitOn ","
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
