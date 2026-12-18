module Main (main) where

import Control.Concurrent.Async (link, withAsync)
import Control.Monad (unless)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Hanmoto.Publication.Storage.Federation (newGcsEnvironment, readOnlyStorageScope)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader)
import Hanmoto.Publication.Storage.Gcs (GcsReadEnvironment, gcsReader)
import Hanmoto.Publication.Thumbnail
import Hanmoto.Renderer
import Hanmoto.Renderer.Chromium (Driver (..), Launcher (..))
import Network.Wai.Handler.Warp qualified as Warp
import Options.Applicative (execParser, flag', fullDesc, helper, info, long, progDesc, (<|>))
import Settei
import Settei.Env
import Settei.Optparse
import System.Environment (getEnvironment, lookupEnv)
import System.Exit (die)
import System.IO (stderr)
import System.Info (os)
import Text.Read (readMaybe)

data Configuration = Configuration
  { token :: !RendererToken,
    root :: !(Maybe Text),
    bucket :: !(Maybe Text),
    platformBackend :: !(Maybe Text),
    platformBucket :: !(Maybe Text),
    port :: !Int,
    concurrency :: !Int
  }

main :: IO ()
main = do
  mode <-
    execParser $
      info (helper <*> (flag' Nothing (long "capture-self-test") <|> (Just <$> diagnosticModeOptions))) $
        fullDesc <> progDesc "Render thumbnails from stored Hanmoto revisions"
  case mode of
    Nothing -> do
      driver <- productionDriver
      checkCapture driver
      recovered <- checkRecovery driver
      case recovered of
        Left failure -> die ("Thumbnail timeout recovery failed: " <> show failure)
        Right _ -> TextIO.hPutStrLn stderr "Timed-out Chromium processes exited and the next capture passed"
    Just selected -> do
      bindings' <-
        either (die . Text.unpack . renderEnvErrorsText) pure $
          bindings [binding (EnvName variable) (rendererKey name) | (variable, name) <- names]
      let contract = deploymentContract (ContractInputs (inputBindings bindings') [] Nothing) configuration
      case prepareDiagnostic selected (describe configuration) (Just contract) of
        DiagnosticRejected failure -> die (Text.unpack failure)
        DiagnosticRendered output -> TextIO.putStr output
        DiagnosticNeedsRuntime runtime -> do
          snapshot <- envSnapshot . map (\(name, value) -> (Text.pack name, Text.pack value)) <$> getEnvironment
          let resolved = resolve (ResolveOptions RejectUnknownKeys) [environmentSource bindings' snapshot] configuration
          case resolutionDiagnostic runtime resolved of
            DiagnosticFailure failure -> die (Text.unpack failure)
            DiagnosticOutput output -> do
              settings <- either (die . Text.unpack . renderErrorsText) pure resolved.answer
              _ <- storage settings
              TextIO.putStr output
            DiagnosticContinue settings -> serve settings

productionDriver :: IO Driver
productionDriver = do
  unless (os == "linux") $ die "Production thumbnail rendering requires Linux namespaces"
  Driver
    <$> require "HANMOTO_RENDERER_NODE"
    <*> require "HANMOTO_CAPTURE_SCRIPT"
    <*> require "HANMOTO_PLAYWRIGHT_MODULE"
    <*> (Just <$> require "HANMOTO_RENDERER_CHROMIUM")
    <*> (Isolated <$> require "HANMOTO_RENDERER_UNSHARE")
  where
    require name = lookupEnv name >>= maybe (die ("Missing " <> name)) pure

checkCapture :: Driver -> IO ()
checkCapture driver = do
  result <- selfTest driver
  case result of
    Left failure -> die ("Thumbnail self-test failed: " <> show failure)
    Right version -> TextIO.hPutStrLn stderr ("Thumbnail fixture colors, namespace isolation and sandbox checks passed with Chromium " <> version)

serve :: Configuration -> IO ()
serve settings = do
  driver <- productionDriver
  selected <- storage settings
  reader <- case selected of
    Left root -> pure (filesystemReader (Text.unpack root))
    Right bucket -> do
      credentials <- newGcsEnvironment [readOnlyStorageScope] :: IO GcsReadEnvironment
      pure (gcsReader credentials bucket)
  ready <- newIORef False
  application <- mkRenderer (RendererSettings reader settings.token driver settings.concurrency 1_000_000) (readIORef ready)
  withAsync (checkCapture driver >> writeIORef ready True) $ \startup -> do
    link startup
    Warp.run settings.port application

storage :: Configuration -> IO (Either Text Text)
storage settings =
  case (settings.root, settings.bucket, settings.platformBackend, settings.platformBucket) of
    (Just root, Nothing, Nothing, Nothing) -> pure (Left root)
    (Nothing, Just bucket, Nothing, Nothing) -> pure (Right bucket)
    (Nothing, Nothing, Just "gcs", Just bucket) -> pure (Right bucket)
    _ -> die "Choose exactly one renderer storage backend"

configuration :: Config Configuration
configuration =
  Configuration
    <$> required
      ( secretSetting (rendererKey "token") "Renderer request token" $
          parsedDecoder "32 random base64url-encoded bytes" (maybe (Left "Invalid renderer token") Right . rendererToken)
      )
    <*> optional (plain "filesystem-root")
    <*> optional (plain "gcs-bucket")
    <*> optional (plain "platform-bucket-backend")
    <*> optional (plain "platform-bucket-name")
    <*> integer "port" 65535 8082
    <*> integer "concurrency" 4 1
  where
    plain name = publicShowSetting (rendererKey name) name (parsedDecoder "nonempty text" nonempty)
    nonempty input = if Text.null (Text.strip input) then Left "Expected nonempty text" else Right input
    integer name upper fallback =
      withDefault
        (publicShowSetting (rendererKey name) name (parsedDecoder "positive integer within range" (bounded upper)))
        (constantDefault (RuleName name) name fallback)
    bounded upper input = case readMaybe (Text.unpack input) of
      Just value | value >= (1 :: Int) && value <= upper -> Right value
      _ -> Left "Expected a positive integer within range"

names :: [(Text, Text)]
names =
  [ ("HANMOTO_RENDERER_TOKEN", "token"),
    ("HANMOTO_RENDERER_FS_ROOT", "filesystem-root"),
    ("HANMOTO_RENDERER_BUCKET", "gcs-bucket"),
    ("NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND", "platform-bucket-backend"),
    ("NAGARE_BUCKET_HANMOTO_PUBLICATIONS_NAME", "platform-bucket-name"),
    ("HANMOTO_RENDERER_PORT", "port"),
    ("HANMOTO_RENDERER_CONCURRENCY", "concurrency")
  ]

rendererKey :: Text -> Key
rendererKey = either (error . show) id . parseKey
