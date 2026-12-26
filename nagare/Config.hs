{-# LANGUAGE ImportQualifiedPost #-}
{-# LANGUAGE OverloadedLabels #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TupleSections #-}

-- | The Hanmoto application: one image, three workloads.
--
--   * the web Service @hanmoto@ runs the management API, the viewer shell and
--     the guest share shell. It reads and writes the bucket, signs view
--     grants and binds the runtime database user.
--   * the Worker @hanmoto-gateway@ serves authored HTML on every host of the
--     content domain. It only reads the bucket and only verifies grants. It
--     binds no database and inherits none of the application's secrets.
--   * the release hook @hanmoto-migrate@ applies migrations as the migration
--     user before the Service and the Worker are promoted.
--
-- The bucket, key set and app database are declared in @Buckets.hs@,
-- @KeySets.hs@ and @AppDatabases.hs@ beside this file and must be accepted
-- first. The content domain is the first one the context lists in
-- @NAGARE_CONTENT_DOMAINS@.
--
-- Settings read from the environment of the planning shell:
--
--   HANMOTO_NAGARE_IMAGE         image repository, without a tag (required)
--   HANMOTO_NAGARE_TAG           image tag (required)
--   HANMOTO_NAGARE_VIEWER_HOST   host of the API and viewer (required)
--   HANMOTO_NAGARE_SHARE_HOST    host of the guest share shell (required)
--   HANMOTO_NAGARE_SHOMEI_URL    Shomei origin (required)
--   HANMOTO_NAGARE_EN_URL        private En origin (required)
--   HANMOTO_NAGARE_SHOMEI_ISSUER     expected token issuer (default: the Shomei origin)
--   HANMOTO_NAGARE_SHOMEI_AUDIENCE   expected token audience (default: hanmoto)
--   HANMOTO_NAGARE_SHOMEI_CLIENT_ID  introspection client (default: hanmoto)
--   HANMOTO_NAGARE_AGENT_SCOPE       machine and delegation scope (default: hanmoto:publish)
--   HANMOTO_NAGARE_UI_ORIGINS    comma-separated HTTPS UI origins (default: empty)
--   HANMOTO_NAGARE_NAMESPACE     namespace (default: personal)
--
--   HANMOTO_NAGARE_BROWSER_CLIENT_ID  enables browser sign-in when set
--   HANMOTO_NAGARE_KANSOKU_URL        collector HTTPS origin (optional)
--   HANMOTO_NAGARE_KANSOKU_SECRET     dedicated ingest Secret name (with collector origin)
--   HANMOTO_NAGARE_ANALYTICS_POLICY_SECRET  dedicated policy reader Secret name
--
--   Optional: take agents' owners from a Meibo directory, all together or none:
--   HANMOTO_NAGARE_MEIBO_URL          Meibo API origin
--   HANMOTO_NAGARE_MEIBO_CLIENT_ID    Shomei client of Hanmoto's Meibo reader
--   HANMOTO_NAGARE_MEIBO_ORGANIZATION Meibo organization whose owner reads are trusted
--   HANMOTO_NAGARE_MEIBO_DATASTORE    Meibo datastore every owner read must come from
--   HANMOTO_NAGARE_MEIBO_AGENTS       "all", or comma-separated Shomei user IDs of agents
--   (HANMOTO_NAGARE_MEIBO_PILOT_AGENTS is the deprecated spelling of a list)
--
--   Optional: let callers associate publications with Mori projects:
--   HANMOTO_NAGARE_MORI_URL           Mori registry API origin
--
-- Application credentials are set once per context:
--
--   nagarectl secret set hanmoto HANMOTO_SHOMEI_CLIENT_SECRET
--   nagarectl secret set hanmoto HANMOTO_EN_KEY
--   nagarectl secret set hanmoto HANMOTO_BROWSER_CLIENT_SECRET
--   nagarectl secret set hanmoto HANMOTO_BROWSER_SESSION_KEY
--   nagarectl secret set hanmoto HANMOTO_MEIBO_CLIENT_SECRET   (Meibo owners only)
--   nagarectl secret set hanmoto HANMOTO_MORI_TOKEN   (Mori associations only; a read principal)
--
-- Review it with:
--   nagarectl app deploy --file nagare/Config.hs --tag TAG --image-resource RESOURCE \
--     --hook-affects hanmoto-migrate=RESOURCE-OF-hanmoto-pg --save-plan DIR
module Main (main) where

import Control.Lens ((&), (.~), (?~))
import Control.Monad (unless)
import Data.Bifunctor (first)
import Data.Char (isAsciiLower, isDigit, isSpace)
import Data.Generics.Labels ()
import Data.Map qualified as Map
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Nagare.Dsl.Application (Application (..), mkApplication)
import Nagare.Dsl.Build (BuildSpec (PrebuiltImage), mkTag)
import Nagare.Dsl.Command (mkCommand)
import Nagare.Dsl.Config (emitApplication)
import Nagare.Dsl.ContentDomain (WorkerHttp (..), contentDomainText, mkContentDomain, mkContentRoute)
import Nagare.Dsl.KeySet (KeySetBinding (..), KeySetUse (..), mkKeySetName)
import Nagare.Dsl.Presets (webService)
import Nagare.Dsl.Task (ConcurrencyPolicy (..), RestartPolicy (..), TaskTrigger (..), mkTask)
import Nagare.Dsl.Task qualified as T
import Nagare.Dsl.Types
  ( BucketBinding (..),
    EnvVar (EnvLiteral, EnvSecretRef),
    HealthScheme (HTTP),
    HttpCheck (..),
    ManagedEnv (..),
    Resources (..),
    ScopedEnvVar,
    appDatabaseBinding,
    mkAppDatabaseName,
    mkBucketName,
    mkDomains,
    mkEnvName,
    mkHttpCheck,
    mkImageRef,
    mkNamespace,
    mkPort,
    mkQuantity,
    mkScale,
    mkSecretName,
    mkServiceName,
    readinessOnly,
    runtimeScoped,
  )
import Nagare.Dsl.Types qualified as Types
import Nagare.Dsl.Worker (defaultProbeTiming, mkHttpProbe, mkTcpProbe, webWorker)
import System.Environment (lookupEnv)

data Settings = Settings
  { imageName :: Text,
    imageTag :: Text,
    namespaceName :: Text,
    viewerHost :: Text,
    shareHost :: Text,
    contentDomainName :: Text,
    shomeiUrl :: Text,
    shomeiIssuer :: Text,
    shomeiAudience :: Text,
    shomeiClientId :: Text,
    browserClientId :: Maybe Text,
    agentScope :: Text,
    enUrl :: Text,
    uiOrigins :: Text,
    kansokuUrl :: Maybe Text,
    kansokuSecret :: Maybe Text,
    analyticsPolicySecret :: Maybe Text,
    rendererSecret :: Maybe Text,
    meiboOwners :: [Maybe Text],
    meiboAgents :: Maybe Text,
    meiboPilotAgents :: Maybe Text,
    moriUrl :: Maybe Text
  }

-- | The optional Meibo owner directory's settings, in 'meiboNames' order; the
-- agent scope follows them.
meiboNames :: [Text]
meiboNames = ["MEIBO_URL", "MEIBO_CLIENT_ID", "MEIBO_ORGANIZATION", "MEIBO_DATASTORE"]

meiboEnv :: Settings -> Either Text [(Text, Text)]
meiboEnv settings = do
  agents <- case (meiboAgents settings, meiboPilotAgents settings) of
    (Just value, Nothing) -> pure (Just ("HANMOTO_MEIBO_AGENTS", value))
    (Nothing, Just value) -> pure (Just ("HANMOTO_MEIBO_PILOT_AGENTS", value))
    (Nothing, Nothing) -> pure Nothing
    (Just _, Just _) -> Left "Set HANMOTO_NAGARE_MEIBO_AGENTS or the deprecated HANMOTO_NAGARE_MEIBO_PILOT_AGENTS, not both"
  case (sequence (meiboOwners settings), agents) of
    (Just values, Just scope) -> pure (("HANMOTO_MEIBO_OWNERS_ENABLED", "true") : zip (map ("HANMOTO_" <>) meiboNames) values <> [scope])
    (_, Nothing) | all (== Nothing) (meiboOwners settings) -> pure []
    _ -> Left "Set every HANMOTO_NAGARE_MEIBO_* setting together or leave them all unset"

literals :: [(Text, Text)] -> Either Text (Map.Map Types.EnvName ScopedEnvVar)
literals pairs =
  Map.fromList <$> traverse (\(name, value) -> (,runtimeScoped (EnvLiteral value)) <$> mkEnvName name) pairs

kansokuEnv :: Settings -> Text -> Either Text (Map.Map Types.EnvName ScopedEnvVar, Map.Map Types.EnvName ScopedEnvVar)
kansokuEnv settings viewerOrigin =
  case (kansokuUrl settings, kansokuSecret settings, analyticsPolicySecret settings) of
    (Nothing, Nothing, Nothing) -> pure (Map.empty, Map.empty)
    (Just collector, Just ingestSecret, Just policySecret) -> do
      let validOrigin authority =
            not (Text.null authority) && not (Text.any (\c -> isSpace c || c `elem` ("/?#@" :: String)) authority)
          dedicatedName secret =
            secret `notElem` ["nagare-secret-hanmoto-runtime", "hanmoto-pg-runtime"]
              && Text.all (\c -> isAsciiLower c || isDigit c || c == '-' || c == '.') secret
      unless (maybe False validOrigin (Text.stripPrefix "https://" collector)) $
        Left "Set HANMOTO_NAGARE_KANSOKU_URL to a collector HTTPS origin"
      unless (dedicatedName ingestSecret && dedicatedName policySecret && ingestSecret /= policySecret) $
        Left "Set a distinct dedicated Secret name for each analytics credential"
      ingest <- secretBinding "HANMOTO_KANSOKU_WRITE_KEY" ingestSecret
      reader <- secretBinding "HANMOTO_ANALYTICS_POLICY_TOKEN" policySecret
      public <-
        literals
          [ ("HANMOTO_KANSOKU_URL", collector),
            ("HANMOTO_KANSOKU_VIEWER_ORIGIN", viewerOrigin),
            ("HANMOTO_ANALYTICS_MANAGEMENT_ORIGIN", viewerOrigin)
          ]
      pure (reader, reader <> ingest <> public)
    _ -> Left "Set the collector URL and both analytics Secret names together or leave them unset"
  where
    secretBinding variable name = do
      key <- mkEnvName variable
      reference <- mkSecretName name
      pure (Map.singleton key (runtimeScoped (EnvSecretRef reference)))

applicationConfig :: Settings -> Either Text Application
applicationConfig settings = do
  appName <- mkServiceName "hanmoto"
  ns <- mkNamespace (namespaceName settings)
  img <- mkImageRef (imageName settings)
  tag <- mkTag (imageTag settings)
  publications <- BucketBinding <$> mkBucketName "hanmoto-publications"
  viewGrants <- mkKeySetName "hanmoto-view-grants"
  database <- appDatabaseBinding <$> mkAppDatabaseName "hanmoto-pg"
  domain <- mkContentDomain (contentDomainName settings)
  route <- mkContentRoute domain []
  let viewerOrigin = "https://" <> viewerHost settings
      shareOrigin = "https://" <> shareHost settings
      content = contentDomainText domain

  -- The management API, the viewer shell and the guest share shell.
  (analyticsApiEnv, analyticsGatewayEnv) <- kansokuEnv settings viewerOrigin
  (rendererApiEnv, renderer) <- case rendererSecret settings of
    Nothing -> pure (Map.empty, [])
    Just name -> do
      unless
        ( name `notElem` ["nagare-secret-hanmoto-runtime", "hanmoto-pg-runtime"]
            && Just name `notElem` [kansokuSecret settings, analyticsPolicySecret settings]
        )
        $ Left "Set a dedicated Secret for the renderer"
      token <- mkEnvName "HANMOTO_RENDERER_TOKEN"
      reference <- mkSecretName name
      endpoint <- literals [("HANMOTO_RENDERER_URL", "http://hanmoto-renderer:8082")]
      rendererEnv <- literals [("HANMOTO_RENDERER_PORT", "8082")]
      command <- mkCommand ["hanmoto-renderer"]
      port <- mkPort 8082
      readiness <- mkHttpProbe "/health/ready" (Just port) HTTP defaultProbeTiming
      cpu <- mkQuantity "1"
      memory <- mkQuantity "1Gi"
      workload <- first Text.pack (webWorker "hanmoto-renderer" (imageName settings))
      let credential = Map.singleton token (runtimeScoped (EnvSecretRef reference))
      pure
        ( endpoint <> credential,
          [ workload
              & #namespace .~ ns
              & #build .~ PrebuiltImage tag
              & #command ?~ command
              & #env .~ (rendererEnv <> credential)
              & #managedEnv .~ NoManagedEnv
              & #buckets .~ [publications]
              & #http ?~ WorkerHttp {port = port, content = Nothing}
              & #readiness ?~ readiness
              & #resources ?~ Resources {cpu = Just cpu, memory = Just memory, cpuLimit = Just cpu, memoryLimit = Just memory}
          ]
        )
  meibo <- meiboEnv settings
  apiPort <- mkPort 8080
  apiEnv <-
    literals $
      [ ("HTTP_PORT", "8080"),
        ("HANMOTO_MANAGEMENT_ENABLED", "true"),
        ("HANMOTO_SHOMEI_URL", shomeiUrl settings),
        ("HANMOTO_SHOMEI_CLIENT_ID", shomeiClientId settings),
        ("HANMOTO_SHOMEI_ISSUER", shomeiIssuer settings),
        ("HANMOTO_SHOMEI_AUDIENCE", shomeiAudience settings),
        ("HANMOTO_SHOMEI_AGENT_SCOPE", agentScope settings),
        ("HANMOTO_EN_URL", enUrl settings),
        ("HANMOTO_STORAGE_BACKEND", "platform"),
        ("HANMOTO_VIEWER_BASE", viewerOrigin),
        ("HANMOTO_SHARE_BASE", shareOrigin),
        ("HANMOTO_CONTENT_DOMAIN", content)
      ]
        <> maybe [] (\client -> [("HANMOTO_BROWSER_ENABLED", "true"), ("HANMOTO_BROWSER_CLIENT_ID", client)]) (browserClientId settings)
        <> [("HANMOTO_MANAGEMENT_ALLOWED_ORIGINS", uiOrigins settings) | not (Text.null (uiOrigins settings))]
        <> meibo
        <> maybe [] (\url -> [("HANMOTO_MORI_URL", url)]) (moriUrl settings)
  -- An application's service cannot bind an app database, so it reads the
  -- runtime user's URL from the Secret the app database review created.
  databaseUrl <- mkEnvName "DATABASE_URL"
  runtimeCredential <- mkSecretName "hanmoto-pg-runtime"
  domains <- mkDomains [(viewerHost settings, True), (shareHost settings, False)]
  ready <-
    mkHttpCheck
      HttpCheck
        { path = "/health/ready",
          checkPort = Nothing,
          scheme = HTTP,
          initialDelay = 0,
          period = 10,
          timeout = 2,
          failureThreshold = 3
        }
  -- Keep one instance: a publish spans several requests against one upload session.
  always <- mkScale 1 3
  api <- webService "hanmoto" (imageName settings)
  let service =
        api
          & #namespace .~ ns
          & #build .~ PrebuiltImage tag
          & #port .~ apiPort
          & #env .~ Map.insert databaseUrl (runtimeScoped (EnvSecretRef runtimeCredential)) (apiEnv <> analyticsApiEnv <> rendererApiEnv)
          & #domains .~ domains
          & #scale ?~ always
          & #probes ?~ readinessOnly ready
          & #buckets .~ [publications]
          & #keySets .~ [KeySetBinding viewGrants Sign]

  -- The content gateway. It names its own executable and reads no application secret.
  gatewayPort <- mkPort 8081
  gatewayCommand <- mkCommand ["hanmoto-gateway"]
  gatewayEnv <-
    literals
      [ ("HANMOTO_GATEWAY_PORT", "8081"),
        ("HANMOTO_CONTENT_DOMAIN", content),
        ("HANMOTO_SHELL_ORIGINS", viewerOrigin <> "," <> shareOrigin)
      ]
  worker <- first Text.pack (webWorker "hanmoto-gateway" (imageName settings))
  let gateway =
        worker
          & #namespace .~ ns
          & #build .~ PrebuiltImage tag
          & #command ?~ gatewayCommand
          & #env .~ (gatewayEnv <> analyticsGatewayEnv)
          & #managedEnv .~ NoManagedEnv
          & #buckets .~ [publications]
          & #keySets .~ [KeySetBinding viewGrants Verify]
          & #http ?~ WorkerHttp {port = gatewayPort, content = Just route}
          & #readiness ?~ mkTcpProbe gatewayPort defaultProbeTiming

  -- Migrations run to completion before the Service and the Worker are promoted.
  migrateName <- mkServiceName "hanmoto-migrate"
  migrate <-
    mkTask
      T.Task
        { T.name = migrateName,
          T.logicalKey = Nothing,
          T.namespace = ns,
          T.trigger = ReleaseOnly,
          T.image = Nothing,
          T.app = Just appName,
          T.command = ["hanmoto-migrate"],
          T.args = ["up"],
          T.env = Map.empty,
          T.resources = Nothing,
          T.timeoutSeconds = Just 600,
          T.concurrencyPolicy = Forbid,
          T.restartPolicy = Never,
          T.backoffLimit = 0,
          T.successfulJobsHistoryLimit = 3,
          T.failedJobsHistoryLimit = 1,
          T.startingDeadlineSeconds = Nothing,
          T.serviceAccount = Nothing,
          T.managedEnv = NoManagedEnv,
          T.appDatabases = [database],
          T.buckets = [],
          T.keySets = []
        }

  mkApplication
    Application
      { name = appName,
        logicalKey = Nothing,
        namespace = ns,
        image = img,
        env = Map.empty,
        databases = [],
        brokers = [],
        access = Nothing,
        service = Just service,
        workers = gateway : renderer,
        tasks = [migrate]
      }

main :: IO ()
main = do
  let required name = lookupEnv name >>= maybe (ioError (userError ("Set " <> name))) (pure . Text.pack)
      optional name fallback = maybe fallback Text.pack <$> lookupEnv name
      nonempty = (>>= \value -> if null value then Nothing else Just value)
  listed <- maybe [] (Text.splitOn "," . Text.pack) <$> lookupEnv "NAGARE_CONTENT_DOMAINS"
  domain <- case filter (not . Text.null) (map Text.strip listed) of
    listedFirst : _ -> pure listedFirst
    [] -> ioError (userError "The context lists no content domain in NAGARE_CONTENT_DOMAINS")
  shomei <- required "HANMOTO_NAGARE_SHOMEI_URL"
  issuer <- lookupEnv "HANMOTO_NAGARE_SHOMEI_ISSUER"
  settings <-
    Settings
      <$> required "HANMOTO_NAGARE_IMAGE"
      <*> required "HANMOTO_NAGARE_TAG"
      <*> optional "HANMOTO_NAGARE_NAMESPACE" "personal"
      <*> required "HANMOTO_NAGARE_VIEWER_HOST"
      <*> required "HANMOTO_NAGARE_SHARE_HOST"
      <*> pure domain
      <*> pure shomei
      <*> pure (fromMaybe shomei (Text.pack <$> issuer))
      <*> optional "HANMOTO_NAGARE_SHOMEI_AUDIENCE" "hanmoto"
      <*> optional "HANMOTO_NAGARE_SHOMEI_CLIENT_ID" "hanmoto"
      <*> (fmap Text.pack . nonempty <$> lookupEnv "HANMOTO_NAGARE_BROWSER_CLIENT_ID")
      <*> optional "HANMOTO_NAGARE_AGENT_SCOPE" "hanmoto:publish"
      <*> required "HANMOTO_NAGARE_EN_URL"
      <*> (Text.strip <$> optional "HANMOTO_NAGARE_UI_ORIGINS" "")
      <*> (fmap Text.pack <$> lookupEnv "HANMOTO_NAGARE_KANSOKU_URL")
      <*> (fmap Text.pack <$> lookupEnv "HANMOTO_NAGARE_KANSOKU_SECRET")
      <*> (fmap Text.pack <$> lookupEnv "HANMOTO_NAGARE_ANALYTICS_POLICY_SECRET")
      <*> (fmap Text.pack . nonempty <$> lookupEnv "HANMOTO_NAGARE_RENDERER_SECRET")
      <*> traverse (\name -> fmap Text.pack . nonempty <$> lookupEnv ("HANMOTO_NAGARE_" <> Text.unpack name)) meiboNames
      <*> (fmap Text.pack . nonempty <$> lookupEnv "HANMOTO_NAGARE_MEIBO_AGENTS")
      <*> (fmap Text.pack . nonempty <$> lookupEnv "HANMOTO_NAGARE_MEIBO_PILOT_AGENTS")
      <*> (fmap Text.pack . nonempty <$> lookupEnv "HANMOTO_NAGARE_MORI_URL")
  either (ioError . userError . Text.unpack) emitApplication (applicationConfig settings)
