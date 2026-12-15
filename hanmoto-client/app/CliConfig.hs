module CliConfig
  ( Target (..),
    BrowserClient (..),
    Credentials (..),
    CliOptions (..),
    cliOptions,
    configure,
    Override,
    AssistSettings (..),
    SetupStatus (..),
    assistOverrides,
    withOverrides,
    configureAssist,
    canonicalEndpoint,
    isDiagnostic,
    configExit,
  )
where

import Baikai.Interactive (InteractiveProvider (..), renderInteractiveProvider)
import Baikai.ThinkingLevel (ThinkingLevel, parseThinkingLevel, renderThinkingLevel)
import Control.Applicative (many, (<|>))
import Control.Monad (guard)
import Data.Aeson (encode, object, (.=))
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (isAlphaNum, isAscii, isControl, toLower)
import Data.Either (isRight)
import Data.List (find, isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (catMaybes, fromMaybe, isJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8)
import Data.Text.IO qualified as TextIO
import Network.URI (URI (..), URIAuth (..), parseURI, unEscapeString)
import Options.Applicative qualified as Options
import Servant.Client (BaseUrl (..), Scheme (..), showBaseUrl)
import Settei hiding (settingKey, settings)
import Settei.Env (Bindings, EnvName (..), binding, bindings, envSnapshot, environmentSource, inputBindings)
import Settei.Optparse
import Settei.Resolve qualified as Resolve
import Settei.Yaml (readYamlSource, renderYamlErrorsText, yamlSourceOptions)
import System.Directory (XdgDirectory (XdgConfig), doesPathExist, getXdgDirectory)
import System.Environment (getEnvironment)
import System.Exit (ExitCode (ExitFailure), exitSuccess, exitWith)
import System.FilePath ((</>))
import System.IO (stderr)
import Text.Read (readMaybe)

data BrowserClient = BrowserClient
  { issuer :: !Text,
    clientId :: !Text,
    redirectUri :: !Text
  }

data Target = Target
  { baseUrl :: !BaseUrl,
    endpoint :: !Text,
    profile :: !(Maybe Text),
    browser :: !(Maybe BrowserClient)
  }

data Credentials = Credentials
  { token :: !(Maybe Text),
    tokenFile :: !(Maybe FilePath)
  }

data Profile = Profile !Text !BaseUrl !(Maybe BrowserClient)

data Settings = Settings
  { server :: !(Maybe (Either Text Text)),
    servers :: !(Either Text [Profile]),
    endpoint :: !(Either Text BaseUrl),
    token :: !(Maybe Text),
    tokenFile :: !(Maybe Text),
    provider :: !(Maybe (Either Text InteractiveProvider)),
    model :: !(Maybe (Either Text Text)),
    effort :: !(Maybe (Either Text ThinkingLevel))
  }

data AssistSettings = AssistSettings
  { provider :: !InteractiveProvider,
    model :: !(Maybe Text),
    effort :: !(Maybe ThinkingLevel)
  }

data SetupStatus = ProfileSelected | UnknownProfile | DirectEndpoint | NoServerSelected

data Override = GenericOverride !CliOverride | NamedOverride !Text !Key !Text

data CliOptions = CliOptions ![FilePath] ![Override] !DiagnosticMode

cliOptions :: Options.Parser CliOptions
cliOptions =
  CliOptions
    <$> configPathOptions
    <*> many
      ( (GenericOverride <$> Options.option overrideReader (Options.long "set" <> Options.metavar "KEY=VALUE" <> Options.help "Override one configuration key"))
          <|> named "server" serverKey "NAME" "Select a named server"
          <|> named "endpoint" endpointKey "URL" "Set a direct management endpoint"
          <|> named "token-file" tokenFileKey "PATH" "Read the Shomei token from a file"
      )
    <*> diagnosticModeOptions
  where
    -- Use Settei's reader through its public parser so key syntax and safe
    -- argument provenance agree with ordinary --set occurrences.
    overrideReader = Options.eitherReader $ \value ->
      case Options.execParserPure Options.defaultPrefs (Options.info overrideOptions mempty) ["--set", value] of
        Options.Success [parsed] -> Right parsed
        _ -> Left "expected a configuration KEY=VALUE"

named :: String -> Key -> String -> String -> Options.Parser Override
named name key metavarName help =
  NamedOverride (Text.pack ("--" <> name)) key <$> Options.strOption (Options.long name <> Options.metavar metavarName <> Options.help help)

assistOverrides :: Options.Parser [Override]
assistOverrides =
  catMaybes
    <$> traverse
      Options.optional
      [ named "provider" providerKey "claude|codex" "Choose the interactive provider",
        named "model" modelKey "MODEL" "Use this provider model",
        named "effort" effortKey "LEVEL" "Set reasoning effort"
      ]

withOverrides :: CliOptions -> [Override] -> CliOptions
withOverrides (CliOptions paths rootOverrides mode) overrides = CliOptions paths (rootOverrides <> overrides) mode

isDiagnostic :: CliOptions -> Bool
isDiagnostic (CliOptions _ _ mode) = mode /= NoDiagnostic

configure :: CliOptions -> IO (Target, Credentials)
configure (CliOptions paths overrides mode) =
  case prepareDiagnostic mode (describe settings) (Just deployment) of
    DiagnosticRejected detail -> configExit 4 detail
    DiagnosticRendered output -> TextIO.putStr output >> exitSuccess
    DiagnosticNeedsRuntime runtime -> do
      (environment, resolved) <- resolveSettings (configExit 3) paths overrides
      let hasFlag key = any ((== key) . overrideKey) overrides
          hasEnv name = isJust (lookup name environment)
          explicitServer = hasFlag serverKey || hasEnv "HANMOTO_SERVER"
          explicitEndpoint = hasFlag endpointKey || hasEnv "HANMOTO_ENDPOINT"
          explicitFile = hasFlag tokenFileKey
          selection = select explicitServer explicitEndpoint explicitFile (hasEnv "HANMOTO_TOKEN_FILE")
          targetRule =
            invariant
              (InvariantRule "selected-target")
              [serverKey, serversKey, endpointKey, tokenKey, tokenFileKey]
              "Select a configured server or use a direct endpoint with legacy credentials"
              (either (pure . violationWithDetail) (const []) . selection)
      case validatedDiagnostic runtime (validate (settingsValidators [targetRule]) (publicReport resolved)) of
        DiagnosticFailure problem -> configExit 4 problem
        DiagnosticOutput output -> TextIO.putStr output >> exitSuccess
        DiagnosticContinue values -> either (configExit 4) pure (selection values)
  where
    deployment = deploymentContract (ContractInputs (inputBindings declarations) [builtIn] Nothing) settings

configureAssist :: CliOptions -> IO (SetupStatus, AssistSettings)
configureAssist (CliOptions paths overrides _) = do
  (environment, resolved) <- resolveSettings (const (configExit 3 "Could not load Hanmoto configuration.")) paths overrides
  let explicitEndpoint = any ((== endpointKey) . overrideKey) overrides || isJust (lookup "HANMOTO_ENDPOINT" environment)
      validated = validate (settingsValidators []) (publicReport resolved)
      invalid = configExit 4 "Invalid Hanmoto configuration for agent assist. See hanmoto help agent."
  case validated.answer of
    Left _ -> invalid
    Right values -> either (const invalid) pure ((,) <$> assistSetup explicitEndpoint values <*> assistSettings values)

assistSetup :: Bool -> Settings -> Either Text SetupStatus
assistSetup explicitEndpoint values = do
  profiles <- values.servers
  selected <- sequence values.server
  _ <- values.endpoint
  pure $ case selected of
    Just name | any (\(Profile label _ _) -> label == name) profiles -> ProfileSelected
    Just _ -> UnknownProfile
    Nothing | explicitEndpoint -> DirectEndpoint
    Nothing -> NoServerSelected

assistSettings :: Settings -> Either Text AssistSettings
assistSettings values =
  AssistSettings
    <$> (fromMaybe InteractiveClaude <$> sequence values.provider)
    <*> sequence values.model
    <*> sequence values.effort

resolveSettings :: (Text -> IO Source) -> [FilePath] -> [Override] -> IO ([(String, String)], ResolveResult Settings)
resolveSettings fileError paths overrides = do
  environment <- getEnvironment
  defaultDir <- getXdgDirectory XdgConfig "hanmoto"
  let defaultPath = defaultDir </> "config.yaml"
  present <- doesPathExist defaultPath
  files <- traverse load ([defaultPath | present] <> paths)
  let snapshot = envSnapshot [(Text.pack key, Text.pack value) | (key, value) <- environment]
      layers = [builtIn] <> files <> [environmentSource declarations snapshot] <> zipWith overrideSource [1 :: Int ..] overrides
  pure (environment, resolve (ResolveOptions RejectUnknownKeys) layers settings)
  where
    load path = readYamlSource (yamlSourceOptions "configuration file") path >>= either (fileError . renderYamlErrorsText) pure

settingsValidators :: [Validator Settings] -> Validators Settings
settingsValidators additional =
  either (error . show) id $
    validators settings $
      [ check (InvariantRule "unique-server-names") [serversKey] "Server profile names must be unique" uniqueNames,
        check
          (InvariantRule "agent-assist-settings")
          [providerKey, modelKey, effortKey]
          "Use claude or codex, a nonempty model identifier and a supported reasoning effort"
          (isRight . assistSettings)
      ]
        <> additional

configExit :: Int -> Text -> IO a
configExit code detail = do
  TextIO.hPutStrLn stderr (Text.stripEnd detail)
  exitWith (ExitFailure code)

overrideKey :: Override -> Key
overrideKey (GenericOverride value) = cliOverrideKey value
overrideKey (NamedOverride _ key _) = key

overrideSource :: Int -> Override -> Source
overrideSource index value = case value of
  GenericOverride generic -> fragment "--set" (cliOverrideSpelling generic) (cliOverrideKey generic) (cliOverrideValue generic)
  NamedOverride label key raw -> fragment label label key (RawText raw)
  where
    fragment option label key raw =
      annotateSource (Map.fromList [("command-line.option", option), ("command-line.spelling", label), ("command-line.occurrence", Text.pack (show index))]) $
        either (error . show) id (sourceFromPairs ("arguments " <> option <> " #" <> Text.pack (show index)) CommandLineSource [(key, raw)])

select :: Bool -> Bool -> Bool -> Bool -> Settings -> Either Text (Target, Credentials)
select explicitServer explicitEndpoint explicitFile ambientFile values = do
  defaultName <- sequence values.server
  profiles <- values.servers
  base <- values.endpoint
  let legacy = explicitEndpoint || isJust values.token || isJust values.tokenFile
      credentials = Credentials values.token (Text.unpack <$> values.tokenFile)
      target name url browser = Target url (Text.pack (showBaseUrl url)) name browser
  if explicitServer && explicitEndpoint
    then Left "Use either a named server or an explicit direct endpoint"
    else
      if not explicitServer && legacy
        then Right (target Nothing base Nothing, credentials)
        else do
          name <- maybe (Left "Configure servers in your Hanmoto user config and select one with --server NAME") Right defaultName
          Profile _ selected browser <- maybe (Left "The selected name does not match a configured server") Right (find (\(Profile label _ _) -> label == name) profiles)
          if isJust values.token || ambientFile || (isJust values.tokenFile && not explicitFile)
            then Left "Remove the legacy bearer settings before using a named server. Supply --token-file explicitly for bearer access"
            else Right (target (Just name) selected browser, credentials)

uniqueNames :: Settings -> Bool
uniqueNames values = case values.servers of
  Left _ -> True
  Right profiles -> Set.size (Set.fromList [name | Profile name _ _ <- profiles]) == length profiles

-- Validate public fields before rendering their raw values in diagnostics.
checkedPublic :: Key -> Text -> Decoder a -> (a -> Text) -> Setting (Either Text a)
checkedPublic key description parse render =
  publicSettingWithRenderer
    key
    description
    (decoder (\setting raw -> Right (either (Left . renderDecodeFailure) Right (runDecoder parse setting raw))))
    (either (const "<invalid>") render)

publicReport :: ResolveResult Settings -> ResolveResult Settings
publicReport resolved = resolved {Resolve.report = clean resolved.report}
  where
    clean report = report {nodes = Map.mapWithKey project report.nodes}
    project key node
      | Resolved _ <- node.outcome,
        Just format <- Map.lookup key formats =
          node {outcome = Resolved (visibleReportedValue (either (const "<invalid>") format resolved.answer))}
      | otherwise = node
    render format = either (const "<invalid>") format
    formats =
      Map.fromList
        [ (serverKey, maybe "<invalid>" (render id) . (.server)),
          (serversKey, render renderProfiles . (.servers)),
          (endpointKey, render (Text.pack . showBaseUrl) . (.endpoint)),
          (providerKey, maybe "<invalid>" (render renderInteractiveProvider) . (.provider)),
          (modelKey, maybe "<invalid>" (render id) . (.model)),
          (effortKey, maybe "<invalid>" (render renderThinkingLevel) . (.effort))
        ]

declarations :: Bindings
declarations =
  either (error . show) id $
    bindings
      [ binding (EnvName "HANMOTO_SERVER") serverKey,
        binding (EnvName "HANMOTO_ENDPOINT") endpointKey,
        binding (EnvName "HANMOTO_TOKEN") tokenKey,
        binding (EnvName "HANMOTO_TOKEN_FILE") tokenFileKey,
        binding (EnvName "HANMOTO_AGENT_ASSIST_PROVIDER") providerKey,
        binding (EnvName "HANMOTO_AGENT_ASSIST_MODEL") modelKey,
        binding (EnvName "HANMOTO_AGENT_ASSIST_EFFORT") effortKey
      ]

builtIn :: Source
builtIn = either (error . show) id (sourceFromPairs "Hanmoto defaults" BuiltInSource [(endpointKey, RawText "http://127.0.0.1:8080"), (serversKey, RawArray [])])

settings :: Config Settings
settings =
  Settings
    <$> optional (checkedPublic serverKey "Selected server profile name" nameDecoder id)
    <*> required (checkedPublic serversKey "Server profiles (name, endpoint and optional issuer, client-id, redirect-uri)" (listDecoder profileDecoder) renderProfiles)
    <*> required (checkedPublic endpointKey "Direct Hanmoto management endpoint" (urlDecoder "an HTTPS management URL or an HTTP loopback URL" (managementUrl True)) (Text.pack . showBaseUrl))
    <*> optional (secretSetting tokenKey "Shomei access token for direct use" textDecoder)
    <*> optional (secretSetting tokenFileKey "Path to a file containing a Shomei token" textDecoder)
    <*> optional (checkedPublic providerKey "Interactive provider for agent assist" providerDecoder renderInteractiveProvider)
    <*> optional (checkedPublic modelKey "Provider model for agent assist" modelDecoder id)
    <*> optional (checkedPublic effortKey "Reasoning effort for agent assist" effortDecoder renderThinkingLevel)

providerDecoder :: Decoder InteractiveProvider
providerDecoder = parsedDecoder "claude or codex" $ \case
  "claude" -> Right InteractiveClaude
  "codex" -> Right InteractiveCodex
  _ -> Left ""

modelDecoder :: Decoder Text
modelDecoder = parsedDecoder "a nonempty model identifier without control characters or a leading dash" $ \raw ->
  let model = Text.strip raw
   in if Text.null model || "-" `Text.isPrefixOf` model || Text.any isControl raw then Left "" else Right model

effortDecoder :: Decoder ThinkingLevel
effortDecoder = parsedDecoder "minimal, low, medium, high, xhigh or max" (maybe (Left "") Right . parseThinkingLevel)

providerKey, modelKey, effortKey :: Key
providerKey = settingKey "agent.assist.provider"
modelKey = settingKey "agent.assist.model"
effortKey = settingKey "agent.assist.effort"

serverKey, serversKey, endpointKey, tokenKey, tokenFileKey :: Key
serverKey = settingKey "server"
serversKey = settingKey "servers"
endpointKey = settingKey "endpoint"
tokenKey = settingKey "token"
tokenFileKey = settingKey "token-file"

settingKey :: Text -> Key
settingKey = either (error . show) id . parseKey

nameDecoder :: Decoder Text
nameDecoder = parsedDecoder "a name containing only letters, digits, hyphens, underscores or dots" $ \name ->
  if not (Text.null name) && Text.all (\c -> isAscii c && (isAlphaNum c || c `elem` ("-_." :: String))) name
    then Right name
    else Left ""

profileDecoder :: Decoder Profile
profileDecoder = decoder $ \key -> \case
  RawObject fields -> do
    let bad :: Text -> Either DecodeFailure a
        bad = Left . decodeFailure key
        allowed = Set.fromList ["name", "endpoint", "issuer", "client-id", "redirect-uri"]
        readField :: Text -> Decoder a -> Either DecodeFailure a
        readField field parser = maybe (bad ("a profile with " <> field)) (runDecoder parser key) (Map.lookup field fields)
    if Map.keysSet fields `Set.isSubsetOf` allowed
      then pure ()
      else bad "a profile using only name, endpoint, issuer, client-id and redirect-uri"
    name <- readField "name" nameDecoder
    endpoint <- readField "endpoint" (urlDecoder "an HTTPS management URL or an HTTP loopback URL" (managementUrl False))
    browser <-
      if all (\field -> Map.notMember field fields) ["issuer", "client-id", "redirect-uri"]
        then pure Nothing
        else Just <$> (BrowserClient <$> readField "issuer" issuerDecoder <*> readField "client-id" clientDecoder <*> readField "redirect-uri" redirectDecoder)
    pure (Profile name endpoint browser)
  _ -> Left (decodeFailure key "a server profile object")
  where
    issuerDecoder = urlDecoder "an HTTPS issuer URL or an HTTP loopback URL" (\raw -> raw <$ managementUrl False raw)
    redirectDecoder = urlDecoder "an exact HTTP loopback callback with an explicit port and path" $ \raw -> do
      (uri, authority) <- absoluteUrl raw
      guard (uriScheme uri == "http:" && loopbackLiteral (uriRegName authority))
      _ <- portNumber authority
      guard (not (null (uriPath uri)) && safePath (uriPath uri))
      pure raw
    clientDecoder = parsedDecoder "a nonempty public client identifier" $ \value ->
      if not (Text.null value) && Text.all (\c -> c > ' ' && c < '\DEL') value then Right value else Left ""

renderProfiles :: [Profile] -> Text
renderProfiles = decodeUtf8 . Lazy.toStrict . encode . map render
  where
    render (Profile name base browser) =
      object $
        ["name" .= name, "endpoint" .= showBaseUrl base]
          <> maybe [] (\client -> ["issuer" .= client.issuer, "client-id" .= client.clientId, "redirect-uri" .= client.redirectUri]) browser

urlDecoder :: Text -> (Text -> Maybe a) -> Decoder a
urlDecoder expected parse = parsedDecoder expected (maybe (Left "") Right . parse)

absoluteUrl :: Text -> Maybe (URI, URIAuth)
absoluteUrl raw = do
  uri <- parseURI (Text.unpack raw)
  authority <- uriAuthority uri
  guard (null (uriQuery uri) && null (uriFragment uri) && null (uriUserInfo authority) && not (null (uriRegName authority)))
  pure (uri, authority)

managementUrl :: Bool -> Text -> Maybe BaseUrl
managementUrl allowBare raw = do
  let input = if allowBare && not ("://" `Text.isInfixOf` raw) then "http://" <> raw else raw
  (uri, authority) <- absoluteUrl input
  let host = map toLower (uriRegName authority)
      path = reverse (dropWhile (== '/') (reverse (uriPath uri)))
  (scheme, defaultPort) <- case map toLower (uriScheme uri) of
    "https:" -> Just (Https, 443)
    "http:" | loopbackLiteral host || host == "localhost" -> Just (Http, 80)
    _ -> Nothing
  guard (safePath path && '%' `notElem` host)
  port <- if null (uriPort authority) then Just defaultPort else portNumber authority
  pure (BaseUrl scheme host port path)

canonicalEndpoint :: Text -> Bool
canonicalEndpoint raw = (Text.pack . showBaseUrl <$> managementUrl False raw) == Just raw

portNumber :: URIAuth -> Maybe Int
portNumber authority = do
  port <- readMaybe (drop 1 (uriPort authority))
  guard (port > 0 && port <= 65535)
  pure port

loopbackLiteral :: String -> Bool
loopbackLiteral host = host == "127.0.0.1" || host == "[::1]"

safePath :: String -> Bool
safePath path =
  let parts = Text.splitOn "/" (Text.pack path)
      safe part =
        let decoded = unEscapeString (Text.unpack part)
         in decoded /= "." && decoded /= ".." && all (\c -> c > ' ' && c /= '\\' && c /= '/') decoded
   in not ("//" `isInfixOf` path) && all safe parts
