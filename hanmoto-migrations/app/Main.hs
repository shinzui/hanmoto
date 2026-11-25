module Main (main) where

import Data.Aeson qualified as Aeson
import Data.ByteString.Lazy.Char8 qualified as Bytes
import Data.Text.IO qualified as Text
import Database.PostgreSQL.Migrate (defaultRunOptions)
import Database.PostgreSQL.Migrate.CLI
import Hanmoto.Migrations (resolvePlan)
import Hanmoto.Migrations.Config (databaseConfig, rejectConfig, resolveEnvironment)
import Hasql.Connection.Settings qualified as Settings
import Options.Applicative (execParser, fullDesc, helper, info, progDesc, (<**>))
import Settei (ResolveResult (..), renderErrorsText)
import System.Exit (exitFailure)

main :: IO ()
main = do
  plan <- resolvePlan
  command <- execParser (info (migrationCommandParser plan <**> helper) (fullDesc <> progDesc "Manage Hanmoto database migrations"))
  settings <- case command of
    Status options -> settingsFor options.connection
    Verify options -> settingsFor options.connection
    Up options -> settingsFor options.connection
    Repair options -> settingsFor options.connection
    _ -> pure mempty
  outcome <- runMigrationCommand (cliEnvironment settings plan defaultRunOptions) command
  case outputFor command of
    TextOutput -> Text.putStrLn (renderMigrationCommandText outcome)
    JsonOutput -> Bytes.putStrLn (Aeson.encode (renderMigrationCommandJson outcome))
  case exitClass outcome of
    ExitSucceeded -> pure ()
    _ -> exitFailure

settingsFor :: ConnectionOptions -> IO Settings.Settings
settingsFor options = case options.databaseSettings of
  Just settings
    | settings == mempty -> rejectConfig "Invalid PostgreSQL connection string.\n"
    | otherwise -> pure settings
  Nothing -> do
    result <- resolveEnvironment [] databaseConfig
    either (rejectConfig . renderErrorsText) pure result.answer

outputFor :: MigrationCommand -> OutputFormat
outputFor command = case command of
  Plan options -> options.output.outputFormat
  Status options -> options.output.outputFormat
  Verify options -> options.output.outputFormat
  List options -> options.output.outputFormat
  Check options -> options.output.outputFormat
  Up options -> options.output.outputFormat
  Repair options -> options.output.outputFormat
  New options -> options.output.outputFormat
