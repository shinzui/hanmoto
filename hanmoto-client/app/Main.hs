module Main (main) where

import Bundle (Asset (..), Bundle (..), readBundle, streamAsset)
import CliConfig (CliOptions, Credentials (..), Target (..), cliOptions, configExit, configure, isDiagnostic)
import Control.Concurrent (threadDelay)
import Control.Exception (IOException, try)
import Control.Monad (forM_, unless, when)
import Control.Monad.Except (ExceptT (..), runExceptT, throwError)
import Control.Monad.IO.Class (liftIO)
import Data.Aeson (ToJSON, encode, object, (.=))
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy.Char8 qualified as Lazy
import Data.KindID qualified as KindID
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isNothing)
import Data.Set qualified as Set
import Data.String (fromString)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Text.IO qualified as TextIO
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication
import Hanmoto.Api.Result (Outcome (..), Problem (..))
import Hanmoto.Client (publicationClient)
import Hanmoto.Publication.Identity (parseRevisionId)
import Hanmoto.Publication.Manifest qualified as Manifest
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Client.TLS (tlsManagerSettings)
import Network.HTTP.Types.Status (statusCode)
import Options.Applicative ((<**>))
import Options.Applicative qualified as Options
import Relay.Pagination (Connection (edges, pageInfo), Edge (node), PageInfo (endCursor, hasNextPage))
import Relay.Pagination.Servant (RelayPageError, forwardPage)
import Servant.Client (ClientEnv, ClientError (..), ClientM, mkClientEnv, runClientM)
import Servant.Client.Generic (AsClientT)
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitFailure)
import System.FilePath (takeBaseName)
import System.IO (IOMode (ReadMode), stderr, withBinaryFile)

data Command
  = Publish PublishOptions
  | Revisions !Text !(Maybe Text)
  | SetCurrent !Text !Text !(Maybe Text)
  | CreateShare !Text !(Maybe Text) !ShareDraft
  | RevokeShare !Text !Text
  | Associate !Text !(Maybe Text) !AssociationRequest
  | Dissociate !Text !(Maybe Text)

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

data ClientConnection = ClientConnection !HTTP.Manager !ClientEnv !(Maybe Text)

data Failure = Local !Text | Remote !Problem | RemotePageError !RelayPageError

type Run a = ExceptT Failure IO a

main :: IO ()
main = do
  arguments <- getArgs
  let info = Options.info (parser <**> Options.helper) (Options.fullDesc <> Options.progDesc "Publish and manage HTML revisions")
      parsed = Options.execParserPure Options.defaultPrefs info arguments
  (options, command) <- case parsed of
    Options.Failure failure
      | (_, ExitFailure _) <- Options.renderFailure failure "hanmoto" ->
          configExit 2 "Invalid command or configuration arguments. See hanmoto --help"
    _ -> Options.handleParseResult parsed
  let missingCommand = configExit 2 "Specify a command. See hanmoto --help"
  when (isNothing command && not (isDiagnostic options)) missingCommand
  (target, credentials) <- configure options
  action <- maybe missingCommand pure command
  selectedToken <- case credentials.tokenFile of
    Nothing -> pure (fromMaybe "" credentials.token)
    Just path -> do
      result <- try @IOException (TextIO.readFile path)
      either (const (die (Local "Could not read the token file"))) (pure . Text.strip) result
  when (Text.null selectedToken || Text.any (<= ' ') selectedToken) $
    die (Local "A valid Shomei access token is required. Supply --server NAME --token-file PATH for a named server")
  manager <- HTTP.newManager tlsManagerSettings {HTTP.managerModifyRequest = \request -> pure request {HTTP.redirectCount = 0}}
  let connection = ClientConnection manager (mkClientEnv manager target.baseUrl) (Just ("Bearer " <> selectedToken))
  result <- try @IOException (runExceptT (execute connection action))
  case result of
    Left _ -> die (Local "Could not read the publication input")
    Right (Left failure) -> die failure
    Right (Right ()) -> pure ()

execute :: ClientConnection -> Command -> Run ()
execute connection@(ClientConnection _ _ token) = \case
  Publish options -> do
    bundle <- liftIO (readBundle options.path) >>= either (throwError . Local) pure
    expected <- parseExpected options.expected
    key <- Just <$> maybe newOperation pure options.operation
    publication <- case options.publication of
      Just supplied -> validatePublication supplied
      Nothing -> do
        identity <- liftIO (KindID.genKindID @"pub")
        createKey <- Just <$> newOperation
        let identifier = KindID.toText identity
            api = publicationClient identifier
            inputName = Text.pack (takeBaseName options.path)
            defaultTitle = if Text.null inputName || inputName == "." then "Publication" else inputName
            draft = PublicationDraft (fromMaybe defaultTitle options.title) Nothing
        _ <- call connection (api.create token Nothing createKey draft)
        pure identifier
    let api = publicationClient publication
    prepared <- call connection (api.prepare token Nothing key bundle.manifest)
    let targets = Map.fromList [(target.digest, target) | target <- prepared.directUploads]
    forM_ prepared.missing $ \digest -> do
      asset <- maybe (throwError (Local "The API requested an unknown digest")) pure (Map.lookup digest bundle.assets)
      case Map.lookup digest targets of
        Just target -> putSigned connection prepared.uploadId asset target
        Nothing -> do
          _ <- call connection (api.upload prepared.uploadId digest token Nothing key (streamAsset asset))
          pure ()
    result <- call connection (api.publish token Nothing key (PublishRequest prepared.uploadId options.message expected options.setCurrent options.association))
    printJson result
    -- The revision is published; a failed association is still a failed command.
    unless (isNothing result.associationFailure) (liftIO exitFailure)
  Revisions publication label -> do
    api <- publicationClient <$> validatePublication publication
    case label of
      Nothing -> collectRevisions connection api token >>= printJson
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
  Dissociate publication operation -> do
    api <- publicationClient <$> validatePublication publication
    key <- maybe newOperation pure operation
    call connection (api.dissociate token Nothing (Just key)) >>= printJson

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

collectRevisions :: ClientConnection -> PublicationRoutes (AsClientT ClientM) -> Maybe Text -> Run [RevisionView]
collectRevisions connection api token = walk Set.empty Nothing id
  where
    walk seen cursor accumulate = do
      page <- callWith connection decodePage (api.history token Nothing (forwardPage 100 cursor) Nothing)
      let append = accumulate . (map (.node) page.edges <>)
      if page.pageInfo.hasNextPage
        then case page.pageInfo.endCursor of
          Just next | Set.notMember next seen -> walk (Set.insert next seen) (Just next) append
          _ -> throwError (Local "Hanmoto returned an invalid revision continuation")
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
callWith (ClientConnection _ environment _) decode request = attempt (2 :: Int)
  where
    attempt remaining = do
      result <- liftIO (runClientM request environment)
      case fmap decode result of
        Right (Right value) -> pure value
        Right (Left (Remote problem)) | problem.retryable && remaining > 0 -> retry remaining
        Right (Left failure) -> throwError failure
        Left (ConnectionError _) | remaining > 0 -> retry remaining
        Left (ConnectionError _) -> throwError (Local "Could not reach Hanmoto")
        Left _ -> throwError (Local "Hanmoto returned an unexpected HTTP response")
    retry remaining = liftIO (threadDelay 250_000) >> attempt (remaining - 1)

putSigned :: ClientConnection -> Text -> Asset -> UploadTarget -> Run ()
putSigned (ClientConnection manager _ _) upload asset target = do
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
      result <- liftIO $ try @HTTP.HttpException (HTTP.withResponse request manager (pure . statusCode . HTTP.responseStatus))
      case result of
        Right status | status >= 200 && status < 300 || status == 412 -> pure ()
        Right status | status < 500 -> throwError (Local "The staging upload failed")
        _ | attempts > 0 -> liftIO (threadDelay 250_000) >> send request (attempts - 1)
        _ -> throwError (Local "The staging upload failed")

parser :: Options.Parser (CliOptions, Maybe Command)
parser =
  (,)
    <$> cliOptions
    <*> Options.optional command
  where
    command =
      Options.hsubparser
        ( Options.command "publish" (Options.info (Publish <$> publishOptions <**> Options.helper) (Options.progDesc "Publish a file or directory"))
            <> Options.command "revisions" (Options.info (revisions <**> Options.helper) (Options.progDesc "Read revision history or a label"))
            <> Options.command "current" (Options.info (current <**> Options.helper) (Options.progDesc "Move the current revision"))
            <> Options.command "share" (Options.info (sharing <**> Options.helper) (Options.progDesc "Create or revoke a guest link"))
            <> Options.command "associate" (Options.info (associate <**> Options.helper) (Options.progDesc "Associate a publication with a Mori project and slug"))
            <> Options.command "dissociate" (Options.info (dissociate <**> Options.helper) (Options.progDesc "Remove a publication's Mori project association"))
        )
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
