module Hanmoto.Migrations.Config
  ( databaseKey,
    databaseConnectionString,
    databaseConfig,
    databaseBinding,
    resolveEnvironment,
    rejectConfig,
  )
where

import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Hasql.Connection.Settings qualified as Settings
import Settei
import Settei.Env
import System.Environment (getEnvironment)
import System.Exit (ExitCode (ExitFailure), exitWith)
import System.IO (stderr)

databaseKey :: Key
databaseKey = either (error . show) id (parseKey "database.url")

databaseConnectionString :: Config Text
databaseConnectionString =
  required
    ( secretSetting databaseKey "PostgreSQL connection string" $
        parsedDecoder "nonempty PostgreSQL connection string" $ \value ->
          let settings = Settings.connectionString value
           in if settings == mempty
                then Left "Expected a PostgreSQL connection string"
                else Right value
    )

databaseConfig :: Config Settings.Settings
databaseConfig = Settings.connectionString <$> databaseConnectionString

databaseBinding :: EnvBinding
databaseBinding = binding (EnvName "DATABASE_URL") databaseKey

resolveEnvironment :: [EnvBinding] -> Config a -> IO (ResolveResult a)
resolveEnvironment additionalBindings config = do
  environment <- getEnvironment
  let snapshot = envSnapshot [(Text.pack name, Text.pack value) | (name, value) <- environment]
      declarations = databaseBinding : additionalBindings
  validatedBindings <- either (rejectConfig . renderEnvErrorsText) pure (bindings declarations)
  pure (resolve (ResolveOptions RejectUnknownKeys) [environmentSource validatedBindings snapshot] config)

rejectConfig :: Text -> IO a
rejectConfig message = TextIO.hPutStr stderr message >> exitWith (ExitFailure 4)
