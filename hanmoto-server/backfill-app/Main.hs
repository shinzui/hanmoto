module Main (main) where

import Control.Monad (forM, unless)
import Data.KindID qualified as KindID
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Effectful (Eff, runEff)
import Effectful.Error.Static (runErrorNoCallStack)
import Hanmoto.Migrations (requireCompatibleDatabase, resolvePlan)
import Hanmoto.Migrations.Config (databaseConnectionString, rejectConfig, resolveEnvironment)
import Hanmoto.Publication.Store (backfillPublicationActivity, publicationKeys)
import Hanmoto.Server.Management (DatabaseEffects)
import Hanmoto.Server.RoleJournal (withRoleFence)
import Hasql.Connection.Settings qualified as Settings
import Kiroku.Store.Connection qualified as Kiroku
import Kiroku.Store.Effect (runStoreResource)
import Kiroku.Store.Effect.Resource (runKirokuStoreWith)
import Kiroku.Store.Error (StoreError)
import Options.Applicative (execParser, fullDesc, helper, info, progDesc, (<**>))
import Settei (ResolveResult (answer), renderErrorsText)
import System.Exit (exitFailure)
import System.IO (stderr)

main :: IO ()
main = do
  execParser (info (pure () <**> helper) (fullDesc <> progDesc "Backfill the Hanmoto publication activity projection"))
  resolved <- resolveEnvironment [] databaseConnectionString
  connection <- either (rejectConfig . renderErrorsText) pure resolved.answer
  let database = Settings.connectionString connection
  plan <- resolvePlan
  requireCompatibleDatabase database plan
  Kiroku.withStore (Kiroku.defaultConnectionSettings connection) $ \store -> do
    let runDatabase :: Eff DatabaseEffects a -> IO (Either StoreError a)
        runDatabase = runEff . runKirokuStoreWith store . runErrorNoCallStack . runStoreResource
    keys <- runDatabase publicationKeys >>= either (const (rejectConfig "Could not list publication identities for the activity backfill")) pure
    counts <- forM keys $ \key ->
      case KindID.parseText @"pub" key of
        Left _ -> failed key "invalid publication identity"
        Right publication ->
          withRoleFence database publication (runDatabase (backfillPublicationActivity publication)) >>= \case
            Right (Right (Right count)) -> do
              TextIO.putStrLn (key <> " " <> Text.pack (show count))
              pure (Just count)
            Right (Right (Left problem)) -> failed key (Text.pack (show problem))
            Right (Left _) -> failed key "database operation failed"
            Left () -> failed key "publication lock unavailable"
    TextIO.putStrLn ("total " <> Text.pack (show (sum [count | Just count <- counts])))
    unless (all (/= Nothing) counts) exitFailure
  where
    failed key message = Nothing <$ TextIO.hPutStrLn stderr (key <> " " <> message)
