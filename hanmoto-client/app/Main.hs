module Main (main) where

import AgentAssist qualified
import Bundle (Asset (..), Bundle (..), readBundle, streamAsset)
import CliConfig (BrowserClient, CliOptions, Credentials (..), Target (..), cliOptions, configExit, configure, isDiagnostic)
import Control.Applicative ((<|>))
import Control.Concurrent (threadDelay)
import Control.Exception (IOException, throwIO, try)
import Control.Monad (forM_, unless, when)
import Control.Monad.Except (ExceptT (..), catchError, runExceptT, throwError)
import Control.Monad.IO.Class (liftIO)
import CredentialStore qualified as CredentialsStore
import Data.Aeson (FromJSON, ToJSON (toJSON), Value (Object), eitherDecodeStrict', encode, object, (.=))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy.Char8 qualified as Lazy
import Data.KindID qualified as KindID
import Data.List (find, nub)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isNothing)
import Data.Set qualified as Set
import Data.String (fromString)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Text.IO qualified as TextIO
import Hanmoto.Api (ServiceApi (management, session))
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication hiding (Credentials)
import Hanmoto.Api.Result (Outcome (..), Problem (..))
import Hanmoto.Client (publicationClient, serviceClient)
import Hanmoto.Publication.Identity (parseRevisionId)
import Hanmoto.Publication.Manifest qualified as Manifest
import Hanmoto.Publication.Revision (operationKey)
import Hanmoto.Session.Api (SessionRoutes (current), SessionView (..))
import Help qualified
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Client.TLS (tlsManagerSettings)
import Network.HTTP.Types.Status (statusCode)
import Options.Applicative ((<**>))
import Options.Applicative qualified as Options
import PersonalAuth qualified
import Relay.Pagination (Connection (edges, pageInfo), Edge (node), PageInfo (endCursor, hasNextPage))
import Relay.Pagination.Servant (ClientPage, RelayPageError, forwardPage)
import Repository qualified as Repo
import Servant.Client (ClientEnv, ClientError (..), ClientM, mkClientEnv, runClientM)
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitFailure, exitSuccess)
import System.FilePath (takeBaseName)
import System.IO (IOMode (ReadMode), hIsTerminalDevice, stderr, stdin, withBinaryFile)
import System.IO.Error (ioeGetErrorString, isUserError)
import Version (appVersionWithGit)
import Web.HttpApiData (FromHttpApiData (parseUrlPiece))

data Command
  = Publish PublishOptions
  | List !(Maybe PublicationStatusFilter) !(Maybe PublicationRelationFilter) !(Maybe Text)
  | Revisions !Text !(Maybe Text)
  | SetCurrent !Text !Text !(Maybe Text)
  | CreateShare !Text !(Maybe Text) !ShareDraft
  | RevokeShare !Text !Text
  | Associate !Text !(Maybe Text) !AssociationRequest
  | Dissociate !Text !(Maybe Text)
  | Logout

data Invocation = Management Command | Guides Help.HelpCommand | AgentAssist AgentAssist.AssistCommand

data PublishOptions = PublishOptions
  { path :: !FilePath,
    publication :: !(Maybe Text),
    title :: !(Maybe Text),
    message :: !(Maybe Text),
    expected :: !(Maybe Text),
    setCurrent :: !Bool,
    association :: !(Maybe AssociationRequest),
    operation :: !(Maybe Text)
  }

data ClientConnection = ClientConnection
  { manager :: !HTTP.Manager,
    environment :: !ClientEnv,
    bearer :: !(Maybe Text),
    person :: !(Maybe Text),
    selectedTarget :: !Target
  }

data Failure = Local !Text | Remote !Problem | RemotePageError !RelayPageError

type Run a = ExceptT Failure IO a

main :: IO ()
main = do
  arguments <- getArgs
  let version = Options.infoOption (Text.unpack appVersionWithGit) (Options.long "version" <> Options.help "Show the version and build revision")
      info = Options.info (parser <**> Options.helper <**> version) (Options.fullDesc <> Options.progDesc "Publish and manage HTML revisions")
      parsed = Options.execParserPure Options.defaultPrefs info arguments
  (options, invocation) <- case parsed of
    Options.Failure failure
      | (_, ExitFailure _) <- Options.renderFailure failure "hanmoto" ->
          configExit 2 "Invalid command or configuration arguments. See hanmoto --help"
    _ -> Options.handleParseResult parsed
  let diagnosticOptions = case invocation of
        Just (AgentAssist command) -> AgentAssist.assistCliOptions options command
        _ -> options
  when (isDiagnostic options) (configure diagnosticOptions >> exitSuccess)
  case invocation of
    Nothing -> configExit 2 "Specify a command. See hanmoto --help"
    Just (Guides command) -> Help.handleHelpCommand command
    Just (AgentAssist command) -> AgentAssist.handleAssist options command
    Just (Management action) -> runManagement options action

runManagement :: CliOptions -> Command -> IO ()
runManagement options action = do
  (target, credentials) <- configure options
  case action of
    Logout -> logout target credentials >> exitSuccess
    _ -> pure ()
  manager <- HTTP.newManager tlsManagerSettings {HTTP.managerModifyRequest = \request -> pure request {HTTP.redirectCount = 0}, HTTP.managerRetryableException = const False}
  let connection token = ClientConnection manager (mkClientEnv manager target.baseUrl) (Just ("Bearer " <> token)) Nothing target
  authenticated <- case (credentials.tokenFile, credentials.token, target.browser) of
    (Just path, _, _) -> do
      result <- try @IOException (TextIO.readFile path)
      token <- either (const (die (Local "Could not read the token file"))) (pure . Text.strip) result
      connection <$> checkedToken token
    (Nothing, Just token, _) -> connection <$> checkedToken token
    (Nothing, Nothing, Nothing) -> die (Local "Supply --token-file for this server. Personal sign-in requires a configured browser client.")
    (Nothing, Nothing, Just client) -> do
      let verify token = do
            let selected = connection token
            identity <- runExceptT (sessionIdentity selected) >>= either die pure
            unless (identity.kind == "person" && not (Text.null identity.subject)) $
              die (Local "Hanmoto did not verify a personal account.")
            pure (identity.subject, selected {person = Just identity.subject})
      (subject, selected) <- credentialAction (personalSession CredentialsStore.desktopStore target client manager verify)
      TextIO.hPutStrLn stderr ("Hanmoto " <> target.endpoint <> " signed in as " <> subject)
      pure selected
  result <- try @IOException (runExceptT (execute authenticated action))
  case result of
    Left problem
      | isUserError problem -> die (Local (Text.pack (ioeGetErrorString problem)))
      | otherwise -> die (Local "Could not read publication input or update local Hanmoto state.")
    Right (Left failure) -> die failure
    Right (Right ()) -> pure ()

credentialAction :: IO a -> IO a
credentialAction action = do
  attempted <- try @IOException (try @PersonalAuth.OAuthFailure action)
  case attempted of
    Left _ -> die (Local "Could not open or lock the local Hanmoto session state. Check your user data directory and try again.")
    Right result -> either authError pure result

personalSession ::
  CredentialsStore.CredentialStore ->
  Target ->
  BrowserClient ->
  HTTP.Manager ->
  (Text -> IO (Text, a)) ->
  IO (Text, a)
personalSession store target client manager verify =
  CredentialsStore.withTargetLock key $ do
    previous <- readItem store key
    let signIn = PersonalAuth.login manager client
    tokens <- case previous of
      Nothing -> signIn
      Just subject -> do
        let account = CredentialsStore.personKey key subject
        readItem store account >>= \case
          Just (Just refreshToken) -> do
            -- A crash after the provider consumed this credential must never replay it.
            store.writeItem account "null"
            attempted <- try @PersonalAuth.OAuthFailure (PersonalAuth.refresh manager client refreshToken)
            case attempted of
              Left PersonalAuth.LoginExpired -> signIn
              Left failure -> throwIO failure
              Right fresh -> pure fresh
          _ -> signIn
    authenticated@(subject, _) <- verify tokens.access
    unless (maybe True (== subject) previous) $
      throwIO (PersonalAuth.OAuthFailure "Sign in as the original account, or run auth logout to switch accounts.")
    store.writeItem (CredentialsStore.personKey key subject) (Lazy.toStrict (encode (Just tokens.replacement)))
    when (isNothing previous) (store.writeItem key (Lazy.toStrict (encode subject)))
    pure authenticated
  where
    key = CredentialsStore.targetKey target client

readItem :: (FromJSON a) => CredentialsStore.CredentialStore -> Text -> IO (Maybe a)
readItem store key = do
  value <- store.readItem key
  traverse (either (const (throwIO CredentialsStore.unavailable)) pure . eitherDecodeStrict') value

logout :: Target -> Credentials -> IO ()
logout target credentials = case (target.browser, credentials.tokenFile, credentials.token) of
  (Just client, Nothing, Nothing) -> credentialAction $ do
    let store = CredentialsStore.desktopStore
        key = CredentialsStore.targetKey target client
    CredentialsStore.withTargetLock key $ do
      subject <- readItem store key
      forM_ subject (store.deleteItem . CredentialsStore.personKey key)
      store.deleteItem key
      TextIO.hPutStrLn stderr ("Cleared personal sign-in for " <> target.endpoint)
  _ -> die (Local "Select a server with browser sign-in to clear its saved login.")

checkedToken :: Text -> IO Text
checkedToken token =
  if Text.null token || Text.any (<= ' ') token
    then die (Local "A valid Shomei access token is required.")
    else pure token

authError :: PersonalAuth.OAuthFailure -> IO a
authError = \case
  PersonalAuth.OAuthFailure detail -> die (Local detail)
  PersonalAuth.LoginExpired -> die (Local "The Shomei response expired. Start sign-in again.")

execute :: ClientConnection -> Command -> Run ()
execute connection = \case
  Publish options -> do
    repository <- liftIO (Repo.findRepository options.path)
    result <- case repository of
      Nothing -> readInput Nothing options.path >>= publishOne connection options
      Just repo -> ExceptT (Repo.withRepository repo (runExceptT (publishFromRepository connection repo options)))
    if isNothing connection.selectedTarget.profile
      then printJson result
      else printJson (publishOutput result)
    -- The revision is published; a failed association is still a failed command.
    unless (isNothing result.associationFailure) (liftIO exitFailure)
  List status relation query ->
    collectPages connection "publication" (\page -> serviceClient.management.list token Nothing page status relation query Nothing) >>= printJson
  Revisions publication label -> do
    api <- publicationClient <$> validatePublication publication
    case label of
      Nothing -> collectPages connection "revision" (\page -> api.history token Nothing page Nothing) >>= printJson
      Just selected -> call connection (api.labelled selected token Nothing) >>= printJson
  SetCurrent publication revision expected -> do
    api <- publicationClient <$> validatePublication publication
    checkRevision revision
    precondition <- parseExpected expected
    key <- Just <$> newOperation
    call connection (api.setCurrent token Nothing key (MoveCurrent revision precondition)) >>= printJson
  CreateShare publication operation draft -> do
    api <- publicationClient <$> validatePublication publication
    forM_ draft.revision checkRevision
    key <- maybe newOperation pure operation
    call connection (api.createShare token Nothing (Just key) draft) >>= printJson
  RevokeShare publication share -> do
    api <- publicationClient <$> validatePublication publication
    _ <- either (const (throwError (Local "Invalid share identity"))) pure (KindID.parseText @"share" share)
    call connection (api.revokeShare share token Nothing) >>= printJson
  Associate publication operation request -> do
    api <- publicationClient <$> validatePublication publication
    key <- maybe newOperation pure operation
    call connection (api.associate token Nothing (Just key) request) >>= printJson
  Logout -> pure ()
  Dissociate publication operation -> do
    api <- publicationClient <$> validatePublication publication
    key <- maybe newOperation pure operation
    call connection (api.dissociate token Nothing (Just key)) >>= printJson
  where
    token = connection.bearer

sessionIdentity :: ClientConnection -> Run SessionView
sessionIdentity connection = call connection (serviceClient.session.current connection.bearer Nothing)

readInput :: Maybe FilePath -> FilePath -> Run Bundle
readInput repository path = liftIO (readBundle repository path) >>= either (throwError . Local) pure

publicationId :: Run Text
publicationId = KindID.toText <$> liftIO (KindID.genKindID @"pub")

publishIntent :: PublishOptions -> Bundle -> Maybe CurrentPrecondition -> Repo.Intent
publishIntent options bundle expected =
  let name = Text.pack (takeBaseName options.path)
      defaultTitle = if Text.null name || name == "." then "Publication" else name
   in Repo.Intent bundle.digest (fromMaybe defaultTitle options.title) options.message expected options.setCurrent options.association

publishOne :: ClientConnection -> PublishOptions -> Bundle -> Run PublishResult
publishOne connection options bundle = do
  expected <- parseExpected options.expected
  key <- maybe newOperation pure options.operation
  (publication, createKey) <- case options.publication of
    Just supplied -> (,Nothing) <$> validatePublication supplied
    Nothing -> (,) <$> publicationId <*> (Just <$> newOperation)
  publishBundle connection bundle publication createKey key (publishIntent options bundle expected) Nothing (const (pure ()))

publishFromRepository :: ClientConnection -> Repo.Repository -> PublishOptions -> Run PublishResult
publishFromRepository connection repo options = do
  bindings <- liftIO (Repo.readBindings repo)
  pending <- liftIO (Repo.readPending repo)
  bundle <- readInput (Just repo.root) options.path
  let endpoint = connection.selectedTarget.endpoint
      forInput entry = entry == repo.input
      currentBinding = find (\entry -> forInput entry.path && entry.endpoint == endpoint) bindings
      currentPending = find (\entry -> forInput entry.path && entry.endpoint == endpoint) pending
      others =
        nub
          ( [entry.endpoint | entry <- bindings, forInput entry.path, entry.endpoint /= endpoint]
              <> [entry.endpoint | entry <- pending, forInput entry.path, entry.endpoint /= endpoint]
          )
      failLocal = throwError . Local
      notify = liftIO . TextIO.hPutStrLn stderr
      ensurePublication selected =
        forM_ options.publication $ \raw -> do
          supplied <- validatePublication raw
          unless (supplied == selected) (failLocal "The explicit publication ID differs from the mapping or pending operation for this path and server.")
      actor = case connection.person of
        Just subject -> pure ("person:" <> subject)
        Nothing -> do
          identity <- sessionIdentity connection
          pure (identity.kind <> ":" <> identity.subject)
      resume item = do
        notify ("Publishing " <> item.publication <> " on " <> endpoint <> " against " <> showExpected item.intent.expected)
        let recordUpload upload = unless (item.upload == Just upload) (liftIO (Repo.savePending repo item {Repo.upload = Just upload}))
        result <-
          publishBundle connection bundle item.publication item.createKey item.publishKey item.intent item.upload recordUpload
            `catchError` \failure -> case failure of
              Remote problem | problem.code == "current_conflict" -> do
                liftIO (Repo.removePending repo item)
                notify ("Current changed on " <> endpoint <> ". Review revisions and deliberately pass --expected-current to retry.")
                throwError failure
              _ -> throwError failure
        unless (result.publication == item.publication) $
          failLocal "Hanmoto returned a different publication for the saved operation."
        liftIO (Repo.finishPending repo item result.current)
        notify ("Commit " <> Text.pack (repo.root <> "/hanmoto.publications.json") <> " to share this binding.")
        pure result
  case currentPending of
    Just item -> do
      ensurePublication item.publication
      originalActor <- actor
      optionalExpected <- parseExpected options.expected
      let expected = optionalExpected <|> item.intent.expected
      unless
        ( item.subject == originalActor
            && item.intent == publishIntent options bundle expected
            && maybe True (== item.publishKey) options.operation
        )
        $ failLocal ("A pending publish on " <> endpoint <> " needs its original account, input and options. Review that operation before retrying.")
      resume item
    Nothing -> do
      (remember, target) <- case currentBinding of
        Just entry -> do
          ensurePublication entry.publication
          pure (True, Just (entry.publication, entry.current))
        Nothing -> do
          unless (null others) (notify ("Other targets for this input are " <> Text.intercalate ", " others <> ". Selected " <> endpoint))
          interactive <- liftIO (hIsTerminalDevice stdin)
          if not interactive
            then pure (False, Nothing)
            else case options.publication of
              Nothing -> (,Nothing) <$> confirm ("Remember this input on " <> endpoint <> "? [y/N]")
              Just supplied -> do
                identifier <- validatePublication supplied
                detail <- call connection ((publicationClient identifier).detail connection.bearer Nothing)
                let current = (.revision) <$> detail.summary.current
                remember <- confirm ("Adopt " <> detail.summary.title <> " (" <> identifier <> ") on " <> endpoint <> " at " <> fromMaybe "no current revision" current <> "? [y/N]")
                pure (remember, Just (identifier, current))
      if remember
        then do
          subject <- actor
          expected <- parseExpected options.expected
          publishKey <- maybe newOperation pure options.operation
          when (isNothing (operationKey publishKey)) (failLocal "The operation key is invalid.")
          (publication, createKey) <- case target of
            Just (identifier, _) -> pure (identifier, Nothing)
            Nothing -> (,) <$> publicationId <*> (Just <$> newOperation)
          let intent = publishIntent options bundle (expected <|> Just (CurrentPrecondition (target >>= snd)))
              item = Repo.Pending repo.input endpoint subject publication currentBinding createKey publishKey intent Nothing
          liftIO (Repo.savePending repo item)
          resume item
        else do
          unless (null others) (failLocal ("Deliberately create or adopt a separate binding on " <> endpoint <> " in an interactive terminal."))
          publishOne connection options bundle
  where
    confirm message = liftIO $ do
      TextIO.hPutStrLn stderr message
      Text.toCaseFold . Text.strip <$> TextIO.getLine >>= \reply -> pure (reply == "y" || reply == "yes")
    showExpected = maybe "any current revision" (\precondition -> fromMaybe "no current revision" precondition.revision)

publishBundle :: ClientConnection -> Bundle -> Text -> Maybe Text -> Text -> Repo.Intent -> Maybe Text -> (Text -> Run ()) -> Run PublishResult
publishBundle connection bundle publication createKey key intent previousUpload recordUpload = do
  let api = publicationClient publication
      token = connection.bearer
      operation = Just key
  forM_ createKey $ \create -> do
    _ <- call connection (api.create token Nothing (Just create) (PublicationDraft intent.title Nothing Nothing))
    pure ()
  prepared <- call connection (api.prepare token Nothing operation bundle.manifest)
  unless (maybe True (== prepared.uploadId) previousUpload) $
    throwError (Local "Hanmoto returned a different upload for the saved operation.")
  recordUpload prepared.uploadId
  let targets = Map.fromList [(target.digest, target) | target <- prepared.directUploads]
  forM_ prepared.missing $ \digest -> do
    asset <- maybe (throwError (Local "The API requested an unknown digest")) pure (Map.lookup digest bundle.assets)
    case Map.lookup digest targets of
      Just target -> putSigned connection prepared.uploadId asset target
      Nothing -> do
        _ <- call connection (api.upload prepared.uploadId digest token Nothing operation (streamAsset asset))
        pure ()
  call connection (api.publish token Nothing operation (PublishRequest prepared.uploadId intent.message intent.expected intent.setCurrent intent.association))

publishOutput :: PublishResult -> Value
publishOutput result = case toJSON result of
  Object fields ->
    let currentUrl = Text.stripSuffix ("/revisions/" <> result.revision) result.viewerUrl
     in Object (KeyMap.insert "currentViewerUrl" (toJSON currentUrl) fields)
  value -> value

newOperation :: Run Text
newOperation = KindID.toText <$> liftIO (KindID.genKindID @"op")

validatePublication :: Text -> Run Text
validatePublication identifier =
  either (const (throwError (Local "Invalid publication identity"))) (pure . KindID.toText) (KindID.parseText @"pub" identifier)

checkRevision :: Text -> Run ()
checkRevision = either (const (throwError (Local "Invalid revision identity"))) (const (pure ())) . parseRevisionId

parseExpected :: Maybe Text -> Run (Maybe CurrentPrecondition)
parseExpected = traverse $ \case
  "none" -> pure (CurrentPrecondition Nothing)
  revision -> CurrentPrecondition (Just revision) <$ checkRevision revision

-- | Gather every page of a Relay listing, refusing a server that repeats a cursor.
collectPages :: ClientConnection -> Text -> (ClientPage -> ClientM (PageOutcome a)) -> Run [a]
collectPages connection subject request = walk Set.empty Nothing id
  where
    walk seen cursor accumulate = do
      page <- callWith connection decodePage (request (forwardPage 100 cursor))
      let append = accumulate . (map (.node) page.edges <>)
      if page.pageInfo.hasNextPage
        then case page.pageInfo.endCursor of
          Just next | Set.notMember next seen -> walk (Set.insert next seen) (Just next) append
          _ -> throwError (Local ("Hanmoto returned an invalid " <> subject <> " continuation"))
        else pure (append [])
    decodePage = \case
      PageOk value -> Right value
      PageInvalid problem -> Left (RemotePageError problem)
      PageUnauthenticated problem -> Left (Remote problem)
      PageForbidden problem -> Left (Remote problem)
      PageNotFound problem -> Left (Remote problem)
      PageInternal problem -> Left (Remote problem)
      PageUnavailable problem -> Left (Remote problem)

call :: ClientConnection -> ClientM (Outcome a) -> Run a
call connection = callWith connection decode
  where
    decode = \case
      Success value -> Right value
      BadRequest problem -> Left (Remote problem)
      Unauthenticated problem -> Left (Remote problem)
      Forbidden problem -> Left (Remote problem)
      NotFound problem -> Left (Remote problem)
      Conflict problem -> Left (Remote problem)
      LimitExceeded problem -> Left (Remote problem)
      InternalFault problem -> Left (Remote problem)
      Unavailable problem -> Left (Remote problem)

callWith :: ClientConnection -> (reply -> Either Failure a) -> ClientM reply -> Run a
callWith connection decode request = attempt (2 :: Int)
  where
    attempt remaining = do
      result <- liftIO (runClientM request connection.environment)
      case fmap decode result of
        Right (Right value) -> pure value
        Right (Left (Remote problem)) | problem.retryable && remaining > 0 -> retry remaining
        Right (Left failure) -> throwError failure
        Left (ConnectionError _) | remaining > 0 -> retry remaining
        Left (ConnectionError _) -> throwError (Local "Could not reach Hanmoto")
        Left _ -> throwError (Local "Hanmoto returned an unexpected HTTP response")
    retry remaining = liftIO (threadDelay 250_000) >> attempt (remaining - 1)

putSigned :: ClientConnection -> Text -> Asset -> UploadTarget -> Run ()
putSigned connection upload asset target = do
  parsed <- liftIO $ try @HTTP.HttpException (HTTP.parseRequest (Text.unpack target.url))
  template <- either (const (throwError invalid)) pure parsed
  let bytes = Manifest.sizeBytes asset.entry.size
      expected = "/staging/" <> encodeUtf8 upload <> "/" <> encodeUtf8 target.digest
      headers = [("Content-Length", Text.pack (show bytes)), ("x-goog-if-generation-match", "0")]
  unless (HTTP.secure template && HTTP.host template == "storage.googleapis.com" && expected `Bytes.isSuffixOf` HTTP.path template && target.headers == headers) $
    throwError invalid
  let body = HTTP.RequestBodyStream (fromIntegral bytes) $ \next ->
        withBinaryFile asset.path ReadMode (\handle -> next (Bytes.hGetSome handle 65_536))
      request =
        template
          { HTTP.method = "PUT",
            HTTP.redirectCount = 0,
            HTTP.requestBody = body,
            -- RequestBodyStream emits the signed Content-Length itself.
            HTTP.requestHeaders = [(fromString "x-goog-if-generation-match", "0")]
          }
  send request (2 :: Int)
  where
    invalid = Local "Hanmoto returned an invalid staging URL"
    send request attempts = do
      result <- liftIO $ try @HTTP.HttpException (HTTP.withResponse request connection.manager (pure . statusCode . HTTP.responseStatus))
      case result of
        Right status | status >= 200 && status < 300 || status == 412 -> pure ()
        Right status | status < 500 -> throwError (Local "The staging upload failed")
        _ | attempts > 0 -> liftIO (threadDelay 250_000) >> send request (attempts - 1)
        _ -> throwError (Local "The staging upload failed")

parser :: Options.Parser (CliOptions, Maybe Invocation)
parser =
  (,)
    <$> cliOptions
    <*> Options.optional command
  where
    command =
      Options.hsubparser
        ( Options.command "help" (Options.info (Guides <$> Help.helpCommandParser <**> Options.helper) (Options.progDesc "Read offline help topics"))
            <> Options.command "agent" (Options.info (AgentAssist <$> AgentAssist.agentParser <**> Options.helper) (Options.progDesc "Get interactive publishing assistance"))
            <> management "publish" (Publish <$> publishOptions) "Publish a file or directory"
            <> management "list" list "List publications you can see"
            <> management "revisions" revisions "Read revision history or a label"
            <> management "current" current "Move the current revision"
            <> management "share" sharing "Create or revoke a guest link"
            <> management "associate" associate "Associate a publication with a Mori project and slug"
            <> management "dissociate" dissociate "Remove a publication's Mori project association"
            <> management "auth" auth "Manage personal sign-in"
        )
    management name action description =
      Options.command name (Options.info (Management <$> action <**> Options.helper) (Options.progDesc description))
    auth = Options.hsubparser (Options.command "logout" (Options.info (pure Logout <**> Options.helper) (Options.progDesc "Clear this server's saved personal sign-in")))
    list =
      List
        <$> Options.optional (urlPieceOption "status" "STATUS" "active (the default) or archived")
        <*> Options.optional (urlPieceOption "relation" "RELATION" "any, owned, managed or editable")
        <*> Options.optional (Options.strOption (Options.long "query" <> Options.metavar "TEXT" <> Options.help "Only titles containing TEXT"))
    revisions = Revisions <$> publicationOption <*> Options.optional (textOption "label" "LABEL")
    current = Options.hsubparser (Options.command "set" (Options.info (setCurrent <**> Options.helper) (Options.progDesc "Set the current revision")))
    setCurrent = SetCurrent <$> publicationOption <*> Options.strArgument (Options.metavar "REVISION") <*> Options.optional expectedOption
    sharing =
      Options.hsubparser
        ( Options.command "create" (Options.info (createShare <**> Options.helper) (Options.progDesc "Create a guest link"))
            <> Options.command "revoke" (Options.info (revokeShare <**> Options.helper) (Options.progDesc "Revoke a guest link"))
        )
    createShare =
      CreateShare
        <$> publicationOption
        <*> Options.optional (textOption "operation-key" "KEY")
        <*> ( ShareDraft
                <$> Options.flag Internal External (Options.long "external" <> Options.help "Request an external share link")
                <*> Options.optional (textOption "revision" "REVISION")
                <*> Options.switch (Options.long "follow-current" <> Options.help "Follow the current revision")
                <*> Options.optional (textOption "note" "NOTE")
                <*> Options.optional (Options.option Options.auto (Options.long "expires-in" <> Options.metavar "SECONDS"))
            )
    revokeShare = RevokeShare <$> publicationOption <*> Options.strArgument (Options.metavar "SHARE")
    associate = Associate <$> publicationOption <*> Options.optional operationOption <*> associationOptions
    dissociate = Dissociate <$> publicationOption <*> Options.optional operationOption

publishOptions :: Options.Parser PublishOptions
publishOptions =
  PublishOptions
    <$> Options.strArgument (Options.metavar "PATH")
    <*> Options.optional publicationOption
    <*> Options.optional (textOption "title" "TITLE")
    <*> Options.optional (textOption "message" "MESSAGE")
    <*> Options.optional expectedOption
    <*> (not <$> Options.switch (Options.long "no-set-current" <> Options.help "Leave the current revision in place"))
    <*> Options.optional associationOptions
    <*> Options.optional operationOption

-- | Both flags or neither. The project may be an alias; Hanmoto stores the canonical one.
associationOptions :: Options.Parser AssociationRequest
associationOptions =
  AssociationRequest
    <$> Options.strOption (Options.long "project" <> Options.metavar "MORI_PROJECT" <> Options.help "Mori project URI, such as mori://namespace/project")
    <*> Options.strOption (Options.long "slug" <> Options.metavar "SLUG" <> Options.help "Lowercase words joined by hyphens, unique within the project")

operationOption :: Options.Parser Text
operationOption = textOption "operation-key" "KEY"

publicationOption :: Options.Parser Text
publicationOption = textOption "publication" "PUBLICATION"

expectedOption :: Options.Parser Text
expectedOption = textOption "expected-current" "REVISION|none"

-- | Accept exactly the words the server accepts for a query parameter.
urlPieceOption :: (FromHttpApiData a) => String -> String -> String -> Options.Parser a
urlPieceOption name metavarName description =
  Options.option
    (Options.eitherReader (either (Left . Text.unpack) Right . parseUrlPiece . Text.pack))
    (Options.long name <> Options.metavar metavarName <> Options.help description)

textOption :: String -> String -> Options.Parser Text
textOption name metavarName = Options.strOption (Options.long name <> Options.metavar metavarName)

printJson :: (ToJSON a) => a -> Run ()
printJson = liftIO . Lazy.putStrLn . encode

die :: Failure -> IO a
die failure = do
  let body = case failure of
        Local detail -> encode (object ["code" .= ("cli_error" :: Text), "detail" .= detail])
        Remote problem -> encode problem
        RemotePageError problem -> encode problem
  Lazy.hPutStrLn stderr body
  exitFailure
