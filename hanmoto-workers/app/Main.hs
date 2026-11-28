{-# LANGUAGE BlockArguments #-}

-- | The @hanmoto-worker@ executable. After proving migrations current it opens
-- one Kiroku store and one Kafka producer and supervises the outbox publisher,
-- maintenance and retention processors. Any processor failure stops the fleet.
module Main (main) where

import Control.Exception (AsyncException (UserInterrupt))
import Control.Monad (unless)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Effectful (liftIO, runEff)
import Effectful.Exception qualified as Eff
import Hanmoto.Migrations (requireCompatibleDatabase, resolvePlan)
import Hanmoto.Migrations.Config (databaseBinding, databaseConnectionString, rejectConfig, resolveEnvironment)
import Hanmoto.Workers.Outbox (KafkaSettings (..), defaultOutboxSettings, outboxProcessors, withKafkaPublisher)
import Hasql.Connection.Settings qualified as Settings
import Kiroku.Store.Connection qualified as Kiroku
import Options.Applicative (execParser, fullDesc, helper, info, progDesc, (<**>))
import Settei
import Settei.Env (EnvName (..), binding, bindings, inputBindings, renderEnvErrorsText)
import Settei.Optparse
import Shibuya.App (AppConfig (..), SupervisionStrategy (StopAllOnFailure), defaultAppConfig, defaultShutdownConfig, runApp, stopAppGracefully, waitApp)
import Shibuya.Telemetry.Effect (runTracingNoop)
import System.IO (BufferMode (LineBuffering), hSetBuffering, stdout)

data WorkerConfig = WorkerConfig
  { database :: !Text,
    kafka :: !KafkaSettings
  }

workerKey :: Text -> Key
workerKey = either (error . show) id . parseKey . ("events." <>)

workerConfig :: Config WorkerConfig
workerConfig =
  WorkerConfig
    <$> databaseConnectionString
    <*> ( KafkaSettings
            <$> required (publicShowSetting (workerKey "kafka-brokers") "Comma-separated Kafka bootstrap brokers" (parsedDecoder "host:port list" brokers))
            <*> withDefault
              (publicShowSetting (workerKey "topic-prefix") "Prefix added to each integration destination" (parsedDecoder "topic prefix" Right))
              (constantDefault (RuleName "no-topic-prefix") "Publish to the contract destination" "")
        )
  where
    brokers input = case filter (not . Text.null) (Text.strip <$> Text.splitOn "," input) of
      [] -> Left "Expected at least one broker"
      listed -> Right listed

main :: IO ()
main = do
  hSetBuffering stdout LineBuffering
  mode <- execParser (info (diagnosticModeOptions <**> helper) (fullDesc <> progDesc "Publish Hanmoto integration events"))
  let runtimeBindings =
        [ binding (EnvName "HANMOTO_KAFKA_BROKERS") (workerKey "kafka-brokers"),
          binding (EnvName "HANMOTO_EVENTS_TOPIC_PREFIX") (workerKey "topic-prefix")
        ]
  declarations <- either (rejectConfig . renderEnvErrorsText) pure (bindings (databaseBinding : runtimeBindings))
  let contract = deploymentContract (ContractInputs (inputBindings declarations) [] Nothing) workerConfig
  case prepareDiagnostic mode (describe workerConfig) (Just contract) of
    DiagnosticRejected problems -> rejectConfig problems
    DiagnosticRendered output -> TextIO.putStr output
    DiagnosticNeedsRuntime runtimeMode -> do
      resolved <- resolveEnvironment runtimeBindings workerConfig
      case resolutionDiagnostic runtimeMode resolved of
        DiagnosticFailure problems -> rejectConfig problems
        DiagnosticOutput output -> TextIO.putStr output
        DiagnosticContinue settings -> run settings

run :: WorkerConfig -> IO ()
run settings = do
  plan <- resolvePlan
  requireCompatibleDatabase (Settings.connectionString settings.database) plan
  Kiroku.withStore (Kiroku.defaultConnectionSettings settings.database) \store ->
    withKafkaPublisher settings.kafka \publisher -> runEff . runTracingNoop $ do
      processors <- outboxProcessors defaultOutboxSettings publisher store
      Eff.mask \restore -> do
        started <- runApp (defaultAppConfig {strategy = StopAllOnFailure}) processors
        case started of
          Left failure -> liftIO (ioError (userError ("hanmoto-worker failed to start: " <> show failure)))
          Right handle -> do
            liftIO (putStrLn "hanmoto-worker publishing the integration outbox")
            outcome <- Eff.try @Eff.SomeException (restore (waitApp handle))
            drained <- stopAppGracefully defaultShutdownConfig handle
            liftIO (unless drained (ioError (userError "hanmoto-worker drain deadline exceeded")))
            case outcome of
              Left exception
                | Just UserInterrupt <- Eff.fromException exception -> liftIO (putStrLn "hanmoto-worker drained")
              Left exception -> Eff.throwIO exception
              Right () -> liftIO (ioError (userError "hanmoto-worker required processor stopped"))
