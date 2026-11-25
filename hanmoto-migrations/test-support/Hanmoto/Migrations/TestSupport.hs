module Hanmoto.Migrations.TestSupport
  ( Fixture,
    withHanmotoSuite,
    withFreshDatabase,
    withHanmotoDatabase,
  )
where

import Data.Text (Text)
import Hanmoto.Migrations (applicationMigrations)
import Keiro.Test.Postgres (Fixture, withFreshDatabase, withMigratedSuiteWith)

withHanmotoSuite :: (Fixture -> IO a) -> IO a
withHanmotoSuite action = do
  application <- either (fail . show) pure applicationMigrations
  withMigratedSuiteWith [application] action

withHanmotoDatabase :: (Text -> IO a) -> IO a
withHanmotoDatabase action =
  withHanmotoSuite (\fixture -> withFreshDatabase fixture action)
