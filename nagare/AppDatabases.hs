{-# LANGUAGE ImportQualifiedPost #-}
{-# LANGUAGE OverloadedLabels #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Hanmoto's PostgreSQL database on a shared server.
--
-- The release hook @hanmoto-migrate@ binds the migration user, which owns the
-- schema. The API binds the runtime user, which reads and writes rows and
-- cannot change the schema. The content gateway binds no database.
--
-- @HANMOTO_NAGARE_DB_SERVER@ names the accepted PostgreSQL server
-- (default @shared-pg@).
--
-- Review it with:
--   nagarectl db app-database plan --config nagare/AppDatabases.hs --save-plan DIR
module Main (main) where

import Control.Lens ((&), (.~))
import Data.Generics.Labels ()
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Text qualified as Text
import Nagare.Dsl.AppDatabase (AppDatabase (..), Ownership (..), mkLogicalDatabaseName, noAppDatabaseAccess)
import Nagare.Dsl.Config (emitAppDatabases)
import Nagare.Dsl.Database (Engine (..))
import Nagare.Dsl.Types (mkAppDatabaseName, mkDatabaseName, mkNamespace, mkServiceName)
import System.Environment (lookupEnv)

hanmotoDatabase :: Text -> Text -> Either Text AppDatabase
hanmotoDatabase namespaceName serverName = do
  name <- mkAppDatabaseName "hanmoto-pg"
  server <- mkDatabaseName serverName
  ns <- mkNamespace namespaceName
  logical <- mkLogicalDatabaseName "hanmoto"
  migrate <- mkServiceName "hanmoto-migrate"
  pure
    AppDatabase
      { name = name,
        logicalKey = Nothing,
        server = server,
        engine = Postgres,
        namespace = ns,
        logicalDatabases = logical :| [],
        access = noAppDatabaseAccess & #owners .~ [migrate],
        ownership = NagareManaged
      }

main :: IO ()
main = do
  namespaceName <- maybe "personal" Text.pack <$> lookupEnv "HANMOTO_NAGARE_NAMESPACE"
  serverName <- maybe "shared-pg" Text.pack <$> lookupEnv "HANMOTO_NAGARE_DB_SERVER"
  either (ioError . userError . Text.unpack) (emitAppDatabases . pure) (hanmotoDatabase namespaceName serverName)
