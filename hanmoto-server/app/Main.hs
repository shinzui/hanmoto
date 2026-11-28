module Main (main) where

import Data.String (fromString)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Data.Time (getCurrentTime)
import Hanmoto.Migrations
  ( DatabaseCompatibility (..),
    checkDatabase,
    requireCompatibleDatabase,
    resolvePlan,
  )
import Hanmoto.Migrations.Config (databaseBinding, databaseConnectionString, rejectConfig, resolveEnvironment)
import Hanmoto.Server.App (mkApp, mkAppWithBrowser)
import Hanmoto.Server.Problem (problemOnException)
import Hasql.Connection.Settings qualified as Settings
import Network.Wai.Handler.Warp qualified as Warp
import Options.Applicative (execParser, fullDesc, helper, info, progDesc, (<**>))
import Servant.Health (ProbeVerdict (..))
import Servant.Health.Check (newFailureTracker, safeCheck, withProbeTimeout)
import Settei
import Settei.Env (EnvName (..), binding, bindings, inputBindings, renderEnvErrorsText)
import Settei.Optparse
import Standalone (StandaloneConfig, standaloneBindings, standaloneConfig, validateStandalone, withStandalone)
import Text.Read (readMaybe)

data ServerConfig = ServerConfig
  { database :: !Text,
    port :: !Int,
    host :: !Text,
    standalone :: !(Maybe StandaloneConfig)
  }

portKey :: Key
portKey = either (error . show) id (parseKey "http.port")

hostKey :: Key
hostKey = either (error . show) id (parseKey "http.host")

serverConfig :: Config ServerConfig
serverConfig =
  ServerConfig
    <$> databaseConnectionString
    <*> withDefault
      (publicShowSetting portKey "HTTP listen port" (parsedDecoder "port in 1–65535" decodePort))
      (constantDefault (RuleName "hanmoto-http-port") "Default HTTP listen port" 8080)
    <*> withDefault
      (publicShowSetting hostKey "HTTP bind address" (parsedDecoder "host" Right))
      (constantDefault (RuleName "hanmoto-http-host") "Default HTTP listener" "*")
    <*> standaloneConfig
  where
    decodePort input = case readMaybe (Text.unpack input) of
      Just port | port > 0 && port <= 65535 -> Right port
      _ -> Left "Expected a port in 1–65535"

main :: IO ()
main = do
  mode <- execParser (info (diagnosticModeOptions <**> helper) (fullDesc <> progDesc "Run the Hanmoto HTTP service"))
  let runtimeBindings = binding (EnvName "HTTP_PORT") portKey : binding (EnvName "HTTP_HOST") hostKey : standaloneBindings
  declarations <- either (rejectConfig . renderEnvErrorsText) pure (bindings (databaseBinding : runtimeBindings))
  let contract = deploymentContract (ContractInputs (inputBindings declarations) [] Nothing) serverConfig
  case prepareDiagnostic mode (describe serverConfig) (Just contract) of
    DiagnosticRejected problems -> rejectConfig problems
    DiagnosticRendered output -> TextIO.putStr output
    DiagnosticNeedsRuntime runtimeMode -> do
      resolved <- resolveEnvironment runtimeBindings serverConfig
      case resolutionDiagnostic runtimeMode resolved of
        DiagnosticFailure problems -> rejectConfig problems
        DiagnosticOutput output -> do
          settings <- either (rejectConfig . renderErrorsText) pure resolved.answer
          _ <- either rejectConfig pure (traverse validateStandalone settings.standalone)
          TextIO.putStr output
        DiagnosticContinue settings -> serve settings

serve :: ServerConfig -> IO ()
serve settings = do
  plan <- resolvePlan
  let database = Settings.connectionString settings.database
  requireCompatibleDatabase database plan
  trackReadiness <- newFailureTracker
  let live = withProbeTimeout 1_000_000 "process" (pure Healthy)
      ready = trackReadiness $ safeCheck "postgres" $ do
        checkDatabase database plan >>= \case
          Compatible -> pure Healthy
          Incompatible -> Unhealthy "migrations" <$> getCurrentTime
          Unavailable -> Unhealthy "postgres" <$> getCurrentTime
  let run =
        Warp.runSettings $
          Warp.setOnExceptionResponse problemOnException $
            Warp.setHost (fromString (Text.unpack settings.host)) $
              Warp.setPort settings.port Warp.defaultSettings
  case settings.standalone of
    Nothing -> mkApp live ready >>= run
    Just config -> withStandalone settings.database config $ \browser management ->
      mkAppWithBrowser browser management live ready >>= run
