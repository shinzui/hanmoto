module Main (main) where

import Control.Monad (when)
import Data.Aeson (eitherDecodeStrict')
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.Foldable (for_)
import Data.List.NonEmpty (NonEmpty)
import Data.Maybe (isNothing)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Text.IO qualified as TextIO
import Data.Time (getCurrentTime)
import Hanmoto.Gateway
import Hanmoto.Gateway.Kansoku
import Hanmoto.Publication.Analytics (PolicyReaderToken, policyReaderToken)
import Hanmoto.Publication.Grant
import Hanmoto.Publication.KeySet qualified as KeySet
import Hanmoto.Publication.Storage.Federation (newGcsEnvironment, readOnlyStorageScope)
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

data Configuration = Configuration
  { domain :: !ContentDomain,
    origins :: ![ShellOrigin],
    keyFile :: !(Maybe Text),
    keySet :: !(Maybe Text),
    localRoot :: !(Maybe Text),
    bucket :: !(Maybe Text),
    platformBackend :: !(Maybe Text),
    platformBucket :: !(Maybe Text),
    port :: !Int,
    cacheSeconds :: !Int,
    kansokuUrl :: !(Maybe HttpsOrigin),
    kansokuKey :: !(Maybe KansokuWriteKey),
    kansokuViewer :: !(Maybe HttpsOrigin),
    analyticsManagement :: !(Maybe HttpsOrigin),
    analyticsReader :: !(Maybe PolicyReaderToken)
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
      -- A malformed public origin can contain user information. Reject it before
      -- Settei builds diagnostics that include public candidates verbatim.
      for_ [kansokuUrlEnv, kansokuViewerEnv, analyticsManagementEnv] $ \name ->
        for_ (lookup (Text.unpack name) environment) $ \raw ->
          when (isNothing (httpsOrigin (Text.pack raw))) $
            reject ("Set " <> name <> " to an HTTPS origin without credentials, path, query or fragment")
      let snapshot = envSnapshot [(Text.pack name, Text.pack value) | (name, value) <- environment]
          resolved = resolve (ResolveOptions RejectUnknownKeys) [environmentSource declarations snapshot] configuration
      case resolutionDiagnostic runtime resolved of
        DiagnosticFailure problem -> reject problem
        DiagnosticOutput output -> do
          settings <- either (reject . renderErrorsText) pure resolved.answer
          _ <- requiredStorage settings
          _ <- requiredKeys settings
          _ <- configuredKansoku settings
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
      -- The platform names these after the bucket and key set declared in nagare/.
      binding (EnvName "NAGARE_KEYSET_HANMOTO_VIEW_GRANTS_DIR") (gatewayKey "verification-key-set-dir"),
      binding (EnvName "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND") (gatewayKey "platform-bucket-backend"),
      binding (EnvName "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_NAME") (gatewayKey "platform-bucket-name"),
      binding (EnvName "HANMOTO_GATEWAY_PORT") (gatewayKey "port"),
      binding (EnvName "HANMOTO_GATEWAY_CACHE_SECONDS") (gatewayKey "cache-seconds"),
      binding (EnvName kansokuUrlEnv) (gatewayKey "kansoku-url"),
      binding (EnvName "HANMOTO_KANSOKU_WRITE_KEY") (gatewayKey "kansoku-write-key"),
      binding (EnvName kansokuViewerEnv) (gatewayKey "kansoku-viewer-origin"),
      binding (EnvName analyticsManagementEnv) (gatewayKey "analytics-management-origin"),
      binding (EnvName "HANMOTO_ANALYTICS_POLICY_TOKEN") (gatewayKey "analytics-policy-token")
    ]

kansokuUrlEnv, kansokuViewerEnv, analyticsManagementEnv :: Text
kansokuUrlEnv = "HANMOTO_KANSOKU_URL"
kansokuViewerEnv = "HANMOTO_KANSOKU_VIEWER_ORIGIN"
analyticsManagementEnv = "HANMOTO_ANALYTICS_MANAGEMENT_ORIGIN"

reject :: Text -> IO a
reject message = TextIO.hPutStrLn stderr message >> exitWith (ExitFailure 4)

requiredStorage :: Configuration -> IO (Either Text Text)
requiredStorage settings = case (settings.localRoot, settings.bucket, settings.platformBackend, settings.platformBucket) of
  (Just root, Nothing, _, _) -> pure (Left root)
  (Nothing, Just bucket, _, _) -> pure (Right bucket)
  (Nothing, Nothing, Just "gcs", Just bucket) -> pure (Right bucket)
  (Nothing, Nothing, Just backend, Just _) -> reject ("The platform bucket backend " <> backend <> " is not supported. The gateway reads GCS or a filesystem.")
  _ -> reject "Choose exactly one gateway storage backend"

requiredKeys :: Configuration -> IO (Either Text Text)
requiredKeys settings = case (settings.keyFile, settings.keySet) of
  (Just file, Nothing) -> pure (Left file)
  (Nothing, Just directory) -> pure (Right directory)
  _ -> reject "Set either a verification keys file or a verification key set directory"

configuredKansoku :: Configuration -> IO (Maybe (KansokuSettings, HttpsOrigin, PolicyReaderToken))
configuredKansoku settings =
  case (settings.kansokuUrl, settings.kansokuKey, settings.kansokuViewer, settings.analyticsManagement, settings.analyticsReader) of
    (Nothing, Nothing, Nothing, Nothing, Nothing) -> pure Nothing
    (Just url, Just key, Just viewer, Just management, Just reader) -> pure (Just (KansokuSettings url key viewer, management, reader))
    _ -> reject "Configure the Kansoku and analytics policy reader settings together or leave them unset"

serve :: Configuration -> IO ()
serve settings = do
  kansoku <- configuredKansoku settings
  storage <- requiredStorage settings
  verifiers <-
    requiredKeys settings >>= \case
      Left file -> do
        keyDocument <- Bytes.readFile (Text.unpack file)
        encodings <- either (const (fail "Invalid public verification key document")) pure (eitherDecodeStrict' @[(Text, Text)] keyDocument)
        keys <-
          either (const (fail "Invalid public verification key encoding")) pure $
            traverse (\(identifier, value) -> (identifier,) <$> Base64.decodeUnpadded (encodeUtf8 value)) encodings
        either (const (fail "Invalid gateway verification keys")) (pure . pure) (newVerifiers keys)
      -- The platform replaces the file in place and asks readers to look at least once a minute.
      Right directory ->
        KeySet.reloading getCurrentTime 30 (KeySet.verifiersFile (Text.unpack directory))
          >>= either (\failure -> fail ("Invalid verification key set: " <> show failure)) pure
  reader <- case storage of
    Left root -> pure (filesystemReader (Text.unpack root))
    Right bucket -> do
      credentials <- newGcsEnvironment [readOnlyStorageScope] :: IO GcsReadEnvironment
      pure (gcsReader credentials bucket)
  let gateway = GatewaySettings settings.domain verifiers reader settings.origins getCurrentTime settings.cacheSeconds 512 1_000_000
      run application = application >>= Warp.run settings.port
  case kansoku of
    Nothing -> run (mkGateway gateway)
    Just (analytics, management, token) -> withKansokuExporter analytics management token (run . mkGatewayWithObserver gateway)

configuration :: Config Configuration
configuration =
  Configuration
    <$> required
      (publicSetting (gatewayKey "content-domain") "Dedicated content domain" (parsedDecoder "content DNS suffix" decodeDomain))
    <*> required
      (publicSetting (gatewayKey "shell-origins") "Comma-separated HTTPS shell origins" (parsedDecoder "HTTPS shell origins" decodeOrigins))
    <*> optional (plain "verification-keys-file" "JSON array of key identifiers and base64url public keys")
    <*> optional (plain "verification-key-set-dir" "Directory of a platform-rotated key set holding public.json")
    <*> optional (plain "filesystem-root" "Local publication storage root")
    <*> optional (plain "gcs-bucket" "Private GCS bucket")
    <*> optional (plain "platform-bucket-backend" "Backend of the bucket the platform bound")
    <*> optional (plain "platform-bucket-name" "Name of the bucket the platform bound")
    <*> integer "port" "Listen port" 1 65_535 8081
    <*> integer "cache-seconds" "Manifest freshness in seconds" 0 30 30
    <*> optional (origin "kansoku-url" "Kansoku collector HTTPS origin")
    <*> optional
      ( secretSetting (gatewayKey "kansoku-write-key") "Kansoku ingest-only write key" $
          parsedDecoder "Kansoku write key" (maybe (Left "Expected an ingest-only Kansoku write key") Right . kansokuWriteKey)
      )
    <*> optional (origin "kansoku-viewer-origin" "Canonical Hanmoto viewer HTTPS origin")
    <*> optional (origin "analytics-management-origin" "Hanmoto management HTTPS origin for policy reads")
    <*> optional
      ( secretSetting (gatewayKey "analytics-policy-token") "Gateway analytics policy reader token" $
          parsedDecoder "32 random base64url-encoded bytes" (maybe (Left "Invalid analytics policy reader token") Right . policyReaderToken)
      )
  where
    origin name description =
      publicSetting (gatewayKey name) description $
        parsedDecoder "HTTPS origin" (maybe (Left "Expected an HTTPS origin without credentials, path, query or fragment") Right . httpsOrigin)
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
