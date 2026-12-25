{-# LANGUAGE MultilineStrings #-}

module Standalone
  ( StandaloneConfig,
    standaloneConfig,
    standaloneBindings,
    validateStandalone,
    withStandalone,
  )
where

import Control.Applicative ((<|>))
import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (withAsync)
import Control.Monad (forM_, forever)
import Data.Aeson (object, (.=))
import Data.ByteString qualified as Bytes
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Time (addUTCTime, getCurrentTime)
import Effectful (Eff, runEff)
import Effectful.Error.Static (runErrorNoCallStack)
import Hanmoto.Collection.Handler (recoverCollectionDeletes)
import Hanmoto.Integration.Events qualified as Integration
import Hanmoto.Publication.Analytics (PolicyReaderToken, policyReaderToken)
import Hanmoto.Publication.Grant qualified as Grant
import Hanmoto.Publication.KeySet qualified as KeySet
import Hanmoto.Publication.Manifest (ManifestFile (..), defaultManifestLimits, sizeBytes)
import Hanmoto.Publication.Storage.Federation (cloudPlatformScope, newGcsEnvironment)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Gcs (GcsEnvironment, gcsReader, gcsWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Publication.Storage.SignedUpload (iamSignBlob, signStagedPut)
import Hanmoto.Publication.Store (recoverAnalyticsConfirmations)
import Hanmoto.Publication.Thumbnail (RendererToken, rendererToken)
import Hanmoto.Server.Authority (Authority (linkPolicies), AuthorityFailure (..))
import Hanmoto.Server.BrowserSession (BrowserConfig (..), BrowserKey, BrowserSession, browserKey, newBrowserSession, pruneBrowserSessions)
import Hanmoto.Server.En (bindStandaloneEn, reconcileMeiboTeams)
import Hanmoto.Server.Management (DatabaseEffects, Management (..), ShareConfig (..), ViewGrantConfig (..), recoverMembershipIntents, storedAssociation)
import Hanmoto.Server.Meibo (AgentScope (..), MeiboConfig (..), newMeiboOwners)
import Hanmoto.Server.Mori (bindMori, unavailableMori)
import Hanmoto.Server.PolicyLinks qualified as PolicyLinks
import Hanmoto.Server.Shomei (ShomeiPolicy (..), authenticateShomei)
import Hanmoto.Server.Thumbnails (ThumbnailWorker (..), runThumbnailCleanup, runThumbnailWorker)
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Connection qualified as Kiroku
import Kiroku.Store.Effect (runStoreResource)
import Kiroku.Store.Effect.Resource (runKirokuStoreWith)
import Kiroku.Store.Error (StoreError)
import Kiroku.Store.Transaction (runTransaction)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Client.TLS (tlsManagerSettings)
import Network.HTTP.Types (hAuthorization, urlEncode)
import Network.URI (URI (..), URIAuth (..), parseURI)
import Settei
import Settei.Env (EnvBinding, EnvName (..), binding)
import Text.Read (readMaybe)

data StandaloneConfig = StandaloneConfig
  { shomeiUrl :: !Text,
    clientId :: !Text,
    clientSecret :: !Text,
    shomeiPolicy :: !ShomeiPolicy,
    enUrl :: !Text,
    enKey :: !Text,
    storage :: !(Maybe StorageConfig),
    viewerBase :: !Text,
    contentDomain :: !Grant.ContentDomain,
    signingKeyId :: !(Maybe Text),
    signingKeyFile :: !(Maybe Text),
    signingKeySet :: !(Maybe Text),
    shareBase :: !(Maybe Text),
    shareDefault :: !Int,
    shareMax :: !Int,
    allowedOrigins :: ![Text],
    browser :: !(Maybe (Text, Text, BrowserKey)),
    moriUrl :: !(Maybe Text),
    moriToken :: !(Maybe Text),
    eventRetentionDays :: !(Maybe Int),
    analyticsReader :: !(Maybe PolicyReaderToken),
    rendererUrl :: !(Maybe Text),
    rendererToken :: !(Maybe RendererToken),
    meiboOwners :: !(Maybe MeiboSettings)
  }

-- | The optional Meibo owner directory. Shōmei's origin comes from @shomei-url@.
data MeiboSettings = MeiboSettings
  { url :: !Text,
    clientId :: !Text,
    clientSecret :: !Text,
    organization :: !Text,
    datastore :: !Text,
    agents :: !(Maybe AgentScope),
    -- | Deprecated spelling of @meibo-agents@ with a list.
    pilotAgents :: !(Maybe (Set.Set Text))
  }

-- | The agents whose owner comes from Meibo, from @meibo-agents@ or the
-- deprecated @meibo-pilot-agents@.
meiboScope :: MeiboSettings -> Either Text AgentScope
meiboScope settings = case (settings.agents, settings.pilotAgents) of
  (Just scope, Nothing) -> Right scope
  (Nothing, Just listed) -> Right (OnlyAgents listed)
  (Just _, Just _) -> Left "Set meibo-agents or the deprecated meibo-pilot-agents, not both.\n"
  (Nothing, Nothing) -> Left "Meibo owners need meibo-agents: all, or comma-separated Shomei user IDs.\n"

data StorageBackend = Local | Cloud | Platform
  deriving stock (Eq, Show)

-- A platform bucket names its own backend and, on Google Cloud, the account that signs.
data StorageConfig = Filesystem !Text | Gcs !Text !Text | PlatformBucket !Text !Text !(Maybe Text)

data SigningSource = SeedFile !Text !Text | RotatingKeySet !Text

standaloneConfig :: Config (Maybe StandaloneConfig)
standaloneConfig =
  whenConfig enabled $
    StandaloneConfig
      <$> required (privateOrigin "shomei-url" "Shomei service origin")
      <*> required (plain "shomei-client-id" "Shomei introspection client ID")
      <*> required (secret "shomei-client-secret" "Shomei introspection client secret")
      <*> ( ShomeiPolicy
              <$> required (plain "shomei-issuer" "Expected Shomei token issuer")
              <*> required (plain "shomei-audience" "Expected Shomei token audience")
              <*> required (publicShowSetting (managementKey "shomei-agent-scope") "Required machine and delegation scope" (parsedDecoder "one scope" scope))
          )
      <*> required (privateOrigin "en-url" "Private En service origin")
      <*> required (secret "en-key" "En read-write service bearer")
      <*> storageConfig
      <*> required (origin "viewer-base" "Standalone viewer origin")
      <*> required (publicSetting (managementKey "content-domain") "Dedicated content DNS suffix" (parsedDecoder "content domain" domain))
      <*> optional (plain "view-signing-key-id" "active view grant key ID")
      <*> optional (plain "view-signing-key-file" "Path to the raw 32-byte Ed25519 signing seed")
      <*> optional (plain "view-key-set-dir" "Directory of a platform-rotated key set holding private.json")
      <*> optional (origin "share-base" "Dedicated guest share origin")
      <*> lifetime "share-default-seconds" "Default share lifetime in seconds" 604_800
      <*> lifetime "share-max-seconds" "Maximum share lifetime in seconds" 7_776_000
      <*> withDefault
        (publicShowSetting (managementKey "allowed-origins") "Comma-separated browser origins" (parsedDecoder "HTTP origins" decodeOrigins))
        (constantDefault (RuleName "management-cors-disabled") "Disable management CORS by default" [])
      <*> whenConfig
        ( withDefault
            (publicShowSetting (managementKey "browser-enabled") "Enable Labs browser sign-in" boolDecoder)
            (constantDefault (RuleName "browser-sign-in-disabled") "Disable browser sign-in by default" False)
        )
        ( (,,)
            <$> required (plain "browser-client-id" "Confidential Shomei browser client ID")
            <*> required (secret "browser-client-secret" "Confidential Shomei browser client secret")
            <*> required (secretSetting (managementKey "browser-session-key") "Browser session encryption key" (parsedDecoder "base64 AES-256 key" browserKey))
        )
      <*> optional (privateOrigin "mori-url" "Mori API origin for project normalization; associations fail without it")
      <*> optional (secret "mori-token" "Bearer token for the Mori API")
      <*> optional (publicShowSetting (managementKey "events-retention-days") "Days to keep hanmoto.v1 facts; unset keeps them" (parsedDecoder "positive days" retentionDays))
      <*> optional
        ( secretSetting (managementKey "analytics-policy-token") "Gateway analytics policy reader token" $
            parsedDecoder "32 random base64url-encoded bytes" (maybe (Left "Invalid analytics policy reader token") Right . policyReaderToken)
        )
      <*> optional (publicShowSetting (managementKey "renderer-url") "Private thumbnail renderer origin" (parsedDecoder "renderer origin" rendererOrigin))
      <*> optional
        ( secretSetting (managementKey "renderer-token") "Thumbnail renderer token" $
            parsedDecoder "32 random base64url-encoded bytes" (maybe (Left "Invalid renderer token") Right . rendererToken)
        )
      <*> whenConfig
        ( withDefault
            (publicShowSetting (managementKey "meibo-owners-enabled") "Take agents' owners from the optional Meibo directory" boolDecoder)
            (constantDefault (RuleName "meibo-owners-disabled") "Resolve every agent owner in En by default" False)
        )
        ( MeiboSettings
            <$> required (privateOrigin "meibo-url" "Meibo API origin")
            <*> required (plain "meibo-client-id" "Shomei client ID of Hanmoto's Meibo reader")
            <*> required (secret "meibo-client-secret" "Shomei client secret of Hanmoto's Meibo reader")
            <*> required (plain "meibo-organization" "Meibo organization whose owner reads are trusted")
            <*> required (plain "meibo-datastore" "Meibo datastore every owner read must come from")
            <*> optional (publicShowSetting (managementKey "meibo-agents") "all, or comma-separated Shomei user IDs of the agents whose owner comes from Meibo" (parsedDecoder "all or Shomei user IDs" agentScope))
            <*> optional (publicShowSetting (managementKey "meibo-pilot-agents") "Deprecated: comma-separated Shomei user IDs; use meibo-agents" (parsedDecoder "Shomei user IDs" listedUsers))
        )
  where
    agentScope input
      | Text.strip input == "all" = Right AllAgents
      | otherwise = OnlyAgents <$> listedUsers input
    listedUsers input = case filter (not . Text.null) (map Text.strip (Text.splitOn "," input)) of
      [] -> Left "Expected at least one Shomei user ID"
      users -> Right (Set.fromList users)
    retentionDays value = case readMaybe (Text.unpack value) of
      Just days | days > 0 && days <= 36_500 -> Right days
      _ -> Left "Expected an integer from 1 to 36500"
    enabled =
      withDefault
        (publicShowSetting (managementKey "enabled") "Enable standalone management" boolDecoder)
        (constantDefault (RuleName "standalone-management-disabled") "Start with the bootstrap probes by default" False)
    decodeOrigins input
      | Text.null (Text.strip input) = Right []
      | otherwise = traverse (originValue False . Text.strip) (Text.splitOn "," input)
    storageConfig =
      (\local cloud platform -> local <|> cloud <|> platform)
        <$> whenEq backend Local (Filesystem <$> required (plain "storage-root" "Filesystem publication storage root"))
        <*> whenEq
          backend
          Cloud
          ( Gcs
              <$> required (plain "storage-bucket" "Private GCS bucket")
              <*> required (plain "upload-signer" "Workload service account email for IAM signBlob")
          )
        <*> whenEq
          backend
          Platform
          ( PlatformBucket
              <$> required (plain "platform-bucket-backend" "Backend of the bucket the platform bound")
              <*> required (plain "platform-bucket-name" "Name of the bucket the platform bound")
              <*> optional (plain "platform-bucket-account" "Google service account the platform bound to this workload")
          )
    backend =
      withDefault
        (publicShowSetting (managementKey "storage-backend") "Filesystem or GCS storage" (parsedDecoder "filesystem, gcs or platform" decodeBackend))
        (constantDefault (RuleName "filesystem-publication-storage") "Default to the filesystem adapter" Local)
    decodeBackend = \case
      "filesystem" -> Right Local
      "gcs" -> Right Cloud
      "platform" -> Right Platform
      _ -> Left "Expected filesystem, gcs or platform"
    lifetime name description fallback =
      withDefault
        (publicShowSetting (managementKey name) description (parsedDecoder "positive seconds" positive))
        (constantDefault (RuleName name) description fallback)
    positive value = case readMaybe (Text.unpack value) of
      Just n | n > 0 && n <= 31_536_000 -> Right n
      _ -> Left "Expected an integer from 1 to 31536000"
    plain name description = publicShowSetting (managementKey name) description (parsedDecoder "nonempty text" nonempty)
    secret name description = secretSetting (managementKey name) description (parsedDecoder "nonempty secret" nonempty)
    origin name description = publicShowSetting (managementKey name) description (parsedDecoder "HTTPS origin or loopback HTTP" (originValue False))
    -- Providers that never leave the cluster may be reached over its own network.
    privateOrigin name description = publicShowSetting (managementKey name) description (parsedDecoder "HTTPS origin, loopback HTTP or cluster service HTTP" (originValue True))
    nonempty value
      | Text.null (Text.strip value) = Left "Expected nonempty text"
      | otherwise = Right value
    scope value = case Text.words value of
      [single] | single == value -> Right value
      _ -> Left "Expected one nonempty scope"
    domain = maybe (Left "Expected a valid content domain") Right . Grant.contentDomain

standaloneBindings :: [EnvBinding]
standaloneBindings =
  -- The platform names these after the bucket and key set declared in nagare/.
  [ binding (EnvName "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND") (managementKey "platform-bucket-backend"),
    binding (EnvName "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_NAME") (managementKey "platform-bucket-name"),
    binding (EnvName "NAGARE_BUCKET_HANMOTO_PUBLICATIONS_SERVICE_ACCOUNT") (managementKey "platform-bucket-account"),
    binding (EnvName "NAGARE_KEYSET_HANMOTO_VIEW_GRANTS_DIR") (managementKey "view-key-set-dir")
  ]
    <> hanmotoBindings

hanmotoBindings :: [EnvBinding]
hanmotoBindings =
  map
    (\(name, setting) -> binding (EnvName ("HANMOTO_" <> name)) (managementKey setting))
    [ ("MANAGEMENT_ENABLED", "enabled"),
      ("MANAGEMENT_ALLOWED_ORIGINS", "allowed-origins"),
      ("SHOMEI_URL", "shomei-url"),
      ("SHOMEI_CLIENT_ID", "shomei-client-id"),
      ("SHOMEI_CLIENT_SECRET", "shomei-client-secret"),
      ("SHOMEI_ISSUER", "shomei-issuer"),
      ("SHOMEI_AUDIENCE", "shomei-audience"),
      ("SHOMEI_AGENT_SCOPE", "shomei-agent-scope"),
      ("EN_URL", "en-url"),
      ("EN_KEY", "en-key"),
      ("STORAGE_BACKEND", "storage-backend"),
      ("STORAGE_ROOT", "storage-root"),
      ("STORAGE_BUCKET", "storage-bucket"),
      ("UPLOAD_SIGNER", "upload-signer"),
      ("VIEWER_BASE", "viewer-base"),
      ("CONTENT_DOMAIN", "content-domain"),
      ("VIEW_SIGNING_KEY_ID", "view-signing-key-id"),
      ("VIEW_SIGNING_KEY_FILE", "view-signing-key-file"),
      ("SHARE_BASE", "share-base"),
      ("SHARE_DEFAULT_SECONDS", "share-default-seconds"),
      ("SHARE_MAX_SECONDS", "share-max-seconds"),
      ("BROWSER_ENABLED", "browser-enabled"),
      ("BROWSER_CLIENT_ID", "browser-client-id"),
      ("BROWSER_CLIENT_SECRET", "browser-client-secret"),
      ("BROWSER_SESSION_KEY", "browser-session-key"),
      ("MORI_URL", "mori-url"),
      ("MORI_TOKEN", "mori-token"),
      ("EVENTS_RETENTION_DAYS", "events-retention-days"),
      ("ANALYTICS_POLICY_TOKEN", "analytics-policy-token"),
      ("RENDERER_URL", "renderer-url"),
      ("RENDERER_TOKEN", "renderer-token"),
      ("MEIBO_OWNERS_ENABLED", "meibo-owners-enabled"),
      ("MEIBO_URL", "meibo-url"),
      ("MEIBO_CLIENT_ID", "meibo-client-id"),
      ("MEIBO_CLIENT_SECRET", "meibo-client-secret"),
      ("MEIBO_ORGANIZATION", "meibo-organization"),
      ("MEIBO_DATASTORE", "meibo-datastore"),
      ("MEIBO_AGENTS", "meibo-agents"),
      ("MEIBO_PILOT_AGENTS", "meibo-pilot-agents")
    ]

managementKey :: Text -> Key
managementKey = either (error . show) id . parseKey . ("management." <>)

originValue :: Bool -> Text -> Either Text Text
originValue allowClusterService value = case parseURI (Text.unpack value) of
  Just uri
    | Just authority <- uri.uriAuthority,
      not (null authority.uriRegName),
      null authority.uriUserInfo,
      null uri.uriQuery,
      null uri.uriFragment,
      uri.uriPath `elem` ["", "/"],
      uri.uriScheme == "https:"
        || (uri.uriScheme == "http:" && authority.uriRegName `elem` ["127.0.0.1", "[::1]"])
        || (allowClusterService && uri.uriScheme == "http:" && ".svc.cluster.local" `Text.isSuffixOf` Text.pack authority.uriRegName) ->
        Right (Text.dropWhileEnd (== '/') value)
  _ -> Left "Expected an HTTPS origin or a numeric loopback HTTP origin"

rendererOrigin :: Text -> Either Text Text
rendererOrigin value =
  case parseURI (Text.unpack value) of
    Just uri
      | Just authority <- uri.uriAuthority,
        authority.uriRegName == "hanmoto-renderer" ->
          let loopback = uri {uriAuthority = Just authority {uriRegName = "127.0.0.1"}}
           in Text.dropWhileEnd (== '/') value <$ originValue True (Text.pack (show loopback))
    _ -> originValue True value

withStandalone :: Text -> StandaloneConfig -> (Maybe BrowserSession -> Management -> IO a) -> IO a
withStandalone connection config action = do
  (shares, storage, signing) <- either (fail . Text.unpack) pure (validateStandalone config)
  manager <- Http.newManager tlsManagerSettings
  renderer <- traverse (Http.parseRequest . Text.unpack) config.rendererUrl
  shomei <- Http.applyBasicAuth (credential config.clientId) (credential config.clientSecret) <$> Http.parseRequest (Text.unpack config.shomeiUrl)
  rawEn <- Http.parseRequest (Text.unpack config.enUrl)
  let en = rawEn {Http.requestHeaders = [(hAuthorization, "Bearer " <> encodeUtf8 config.enKey)]}
  signer <- case signing of
    SeedFile identifier file -> do
      seed <- Bytes.readFile (Text.unpack file)
      either (const (fail "Invalid Ed25519 view signing key")) (pure . pure) (Grant.newSigner identifier seed)
    -- The platform replaces the file in place and asks readers to look at least once a minute.
    RotatingKeySet directory ->
      KeySet.reloading getCurrentTime 30 (KeySet.signerFile (Text.unpack directory))
        >>= either (\failure -> fail ("Invalid view signing key set: " <> show failure)) pure
  (reader, writer, upload) <- case storage of
    Filesystem localRoot -> do
      let root = Text.unpack localRoot
      pure (filesystemReader root, filesystemWriter root, Nothing)
    PlatformBucket {} -> fail "Unsupported platform bucket"
    Gcs bucket serviceAccount -> do
      credentials <- newGcsEnvironment [cloudPlatformScope] :: IO GcsEnvironment
      let sign = iamSignBlob credentials serviceAccount
          signedUpload identifier file = do
            now <- getCurrentTime
            signStagedPut sign serviceAccount bucket now 600 identifier file.sha256Digest (sizeBytes file.size)
      pure (gcsReader credentials bucket, gcsWriter credentials bucket, Just signedUpload)
  meibo <-
    traverse
      ( \settings -> do
          scope <- either (fail . Text.unpack) pure (meiboScope settings)
          newMeiboOwners manager $
            MeiboConfig settings.url config.shomeiUrl settings.clientId settings.clientSecret settings.organization settings.datastore scope
      )
      config.meiboOwners
  Kiroku.withStore (Kiroku.defaultConnectionSettings connection) $ \store -> do
    let database = Settings.connectionString connection
        publisher = Publisher reader writer database defaultManifestLimits 1_000_000
        authenticate = authenticateShomei manager shomei config.shomeiPolicy
        runDatabase :: Eff DatabaseEffects b -> IO (Either StoreError b)
        runDatabase = runEff . runKirokuStoreWith store . runErrorNoCallStack . runStoreResource
        authority = bindStandaloneEn manager en authenticate (persistDelegation runDatabase config.shomeiPolicy.issuer) meibo
        grants = ViewGrantConfig signer config.contentDomain 600 getCurrentTime
    mori <- case config.moriUrl of
      Nothing -> pure unavailableMori
      Just url -> do
        endpoint <- Http.parseRequest (Text.unpack url)
        let headers = [(hAuthorization, "Bearer " <> encodeUtf8 token) | Just token <- [config.moriToken]]
        pure (bindMori manager endpoint {Http.requestHeaders = headers})
    let reconcile =
          PolicyLinks.reconcilePolicyLinks
            (runDatabase PolicyLinks.unlinked)
            authority.linkPolicies
            (runDatabase . runTransaction . mapM_ PolicyLinks.markLinked)
    let management = Management authority publisher runDatabase config.viewerBase upload (Just grants) shares (storedAssociation runDatabase) config.allowedOrigins mori config.analyticsReader
    browser <- traverse (\(identifier, clientSecret, key) -> newBrowserSession (BrowserConfig config.viewerBase config.shomeiPolicy.issuer identifier clientSecret key) manager database authenticate) config.browser
    -- Facts the Kafka relay has not copied are never pruned.
    let pruneFacts = forM_ config.eventRetentionDays $ \days -> forever $ do
          now <- getCurrentTime
          _ <- runDatabase (runTransaction (Integration.pruneFactsTx (addUTCTime (negate (fromIntegral days * 86_400)) now)))
          threadDelay 3_600_000_000
    let recoverMemberships = forever $ recoverMembershipIntents management >> threadDelay 30_000_000
    let recoverCollections = forever $ recoverCollectionDeletes management >> threadDelay 30_000_000
    let recoverAnalytics = forM_ config.analyticsReader $ \_ -> forever $ do
          _ <- runDatabase recoverAnalyticsConfirmations
          threadDelay 30_000_000
    let captureThumbnails = forM_ (liftA2 (,) renderer config.rendererToken) $ \(endpoint, token) ->
          runThumbnailWorker (ThumbnailWorker publisher runDatabase manager endpoint token)
        mirrorTeams = forM_ meibo (reconcileMeiboTeams manager en)
    withAsync recoverMemberships $ \_ -> withAsync recoverCollections $ \_ -> withAsync reconcile $ \_ ->
      withAsync mirrorTeams $ \_ ->
        withAsync pruneFacts $ \_ ->
          withAsync recoverAnalytics $ \_ ->
            withAsync (runThumbnailCleanup publisher runDatabase) $ \_ ->
              withAsync captureThumbnails $ \_ ->
                case browser of
                  Nothing -> action Nothing management
                  Just _ -> withAsync (pruneBrowserSessions management) $ \_ -> action browser management
  where
    credential = urlEncode True . encodeUtf8

-- | Check the choices that span several settings before any provider is contacted.
validateStandalone :: StandaloneConfig -> Either Text (Maybe ShareConfig, StorageConfig, SigningSource)
validateStandalone config = do
  case config.browser of
    Just (identifier, _, _)
      | not ("https://" `Text.isPrefixOf` config.viewerBase)
          || originValue False config.shomeiPolicy.issuer /= Right config.shomeiPolicy.issuer
          || not ("https://" `Text.isPrefixOf` config.shomeiPolicy.issuer)
          || identifier == config.clientId ->
          Left "Browser sign-in requires HTTPS origins and a separate Shomei browser client.\n"
    _ -> Right ()
  case (config.rendererUrl, config.rendererToken) of
    (Nothing, Nothing) -> Right ()
    (Just _, Just _) -> Right ()
    _ -> Left "Set HANMOTO_RENDERER_URL and HANMOTO_RENDERER_TOKEN together.\n"
  mapM_ meiboScope config.meiboOwners
  (,,) <$> validateSharing config <*> storage <*> signing
  where
    storage = case config.storage of
      Just (PlatformBucket "gcs" bucket (Just account)) -> Right (Gcs bucket account)
      Just (PlatformBucket "gcs" _ Nothing) -> Left "The platform bucket names no Google service account to sign uploads.\n"
      Just (PlatformBucket backend _ _) -> Left ("The platform bucket backend " <> backend <> " is not supported. Hanmoto stores publications in GCS or on a filesystem.\n")
      Just chosen -> Right chosen
      Nothing -> Left "Missing publication storage configuration.\n"
    signing = case (config.signingKeySet, config.signingKeyId, config.signingKeyFile) of
      (Just directory, Nothing, Nothing) -> Right (RotatingKeySet directory)
      (Nothing, Just identifier, Just file) -> Right (SeedFile identifier file)
      _ -> Left "Set either a view key set directory or a view signing key ID with its seed file.\n"

validateSharing :: StandaloneConfig -> Either Text (Maybe ShareConfig)
validateSharing config = traverse configureShares config.shareBase
  where
    configureShares base = case parseURI (Text.unpack base) >>= hostHeader of
      Just host
        | Just host /= (parseURI (Text.unpack config.viewerBase) >>= hostHeader),
          config.shareDefault <= config.shareMax ->
            Right (ShareConfig base (encodeUtf8 host) config.shareDefault config.shareMax)
      _ -> Left "Set a separate share origin and a default share lifetime at or below the maximum.\n"
    hostHeader uri = do
      authority <- uri.uriAuthority
      let standard = if uri.uriScheme == "https:" then ":443" else ":80"
          port = if authority.uriPort == standard then "" else authority.uriPort
      pure (Text.toLower (Text.pack (authority.uriRegName <> port)))

persistDelegation ::
  (forall b. Eff DatabaseEffects b -> IO (Either StoreError b)) ->
  Text ->
  Text ->
  Text ->
  Text ->
  IO (Either AuthorityFailure ())
persistDelegation runDatabase issuer session agent represented = do
  saved <-
    runDatabase
      $ runTransaction
      $ Tx.statement
        (object ["issuer" .= issuer, "session" .= session, "agent" .= agent, "represented" .= represented])
      $ preparable
        """
        INSERT INTO hanmoto.delegated_sessions AS bindings (issuer, session_id, agent_user_id, represented_user_id)
        SELECT issuer, session, agent, represented
        FROM jsonb_to_record($1) AS request(issuer text, session text, agent text, represented text)
        ON CONFLICT (issuer, session_id) DO UPDATE SET session_id = excluded.session_id
          WHERE bindings.agent_user_id = excluded.agent_user_id
            AND bindings.represented_user_id = excluded.represented_user_id
        RETURNING true
        """
        (Enc.param (Enc.nonNullable Enc.jsonb))
        (Dec.rowMaybe (Dec.column (Dec.nonNullable Dec.bool)))
  pure $ case saved of
    Right (Just True) -> Right ()
    Right _ -> Left InvalidCredentials
    Left _ -> Left AuthorityUnavailable
