{-# LANGUAGE TemplateHaskell #-}
{-# OPTIONS_GHC -fplugin=Database.PostgreSQL.Migrate.Embed.RecompilePlugin #-}

module Hanmoto.Migrations
  ( applicationMigrations,
    resolvePlan,
    checkDatabase,
    requireCompatibleDatabase,
    DatabaseCompatibility (..),
  )
where

import Data.List.NonEmpty (NonEmpty (..))
import Data.Set qualified as Set
import Database.PostgreSQL.Migrate
  ( DefinitionError,
    MigrationComponent,
    MigrationPlan,
    connectionProviderFromSettings,
    defaultRunOptions,
    migrationComponentFromEmbeddedSql,
    migrationPlan,
  )
import Database.PostgreSQL.Migrate.Embed (embedMigrationManifest)
import Hasql.Connection.Settings qualified as Settings
import Keiro.Migrations (handshakePassed, keiroMigrations, missingMigrations)
import Kiroku.Store.Migrations (kirokuMigrations)
import System.Timeout (timeout)

applicationMigrations :: Either DefinitionError MigrationComponent
applicationMigrations =
  migrationComponentFromEmbeddedSql
    "hanmoto"
    (Set.singleton "keiro")
    $(embedMigrationManifest "migrations/application/manifest")

resolvePlan :: IO MigrationPlan
resolvePlan = do
  kiroku <- either (fail . show) pure kirokuMigrations
  keiro <- either (fail . show) pure keiroMigrations
  hanmoto <- either (fail . show) pure applicationMigrations
  either (fail . show) pure (migrationPlan (kiroku :| [keiro, hanmoto]))

data DatabaseCompatibility
  = Compatible
  | Incompatible
  | Unavailable
  deriving stock (Eq, Show)

-- Keep connection settings and database diagnostics out of public probes.
checkDatabase :: Settings.Settings -> MigrationPlan -> IO DatabaseCompatibility
checkDatabase settings plan = do
  result <- timeout 2_000_000 (missingMigrations defaultRunOptions (connectionProviderFromSettings settings) plan)
  pure $ case result of
    Just (Right handshake)
      | handshakePassed handshake -> Compatible
      | otherwise -> Incompatible
    _ -> Unavailable

requireCompatibleDatabase :: Settings.Settings -> MigrationPlan -> IO ()
requireCompatibleDatabase settings plan =
  checkDatabase settings plan >>= \case
    Compatible -> pure ()
    Incompatible -> fail "Database migrations are incompatible. Run hanmoto-migrate status and verify."
    Unavailable -> fail "Database compatibility check could not reach PostgreSQL."
