{-# LANGUAGE DeriveAnyClass #-}
{-# LANGUAGE ImportQualifiedPost #-}
{-# LANGUAGE OverloadedRecordDot #-}

module Repository
  ( Repository (..),
    Binding (..),
    Intent (..),
    Pending (..),
    findRepository,
    findWorktree,
    publicationMapping,
    withRepository,
    readBindings,
    readPending,
    savePending,
    finishPending,
    removePending,
  )
where

import CliConfig (canonicalEndpoint)
import Control.Exception (IOException, bracket, bracketOnError, catchJust, throwIO, try)
import Control.Monad (unless, when)
import Data.Aeson (FromJSON (..), ToJSON (..), eitherDecode, encode, object, withObject, (.:), (.=))
import Data.ByteString.Lazy qualified as Lazy
import Data.Either (isRight)
import Data.KindID qualified as KindID
import Data.List (sortOn)
import Data.Maybe (isJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import GHC.Generics (Generic)
import Hanmoto.Api.Publication (AssociationRequest, CurrentPrecondition)
import Hanmoto.Publication.Identity (parseRevisionId)
import Hanmoto.Publication.Revision (operationKey)
import LocalLock (privateDirectory, withLocalLock)
import System.Directory (canonicalizePath, removeFile, renameFile)
import System.Exit (ExitCode (ExitSuccess))
import System.FilePath (isAbsolute, isRelative, makeRelative, normalise, splitDirectories, takeDirectory, (</>))
import System.IO (hClose, hFlush, openBinaryTempFile)
import System.IO.Error (isDoesNotExistError)
import System.Posix.Files (getSymbolicLinkStatus, isRegularFile)
import System.Posix.IO (OpenMode (ReadOnly), closeFd, defaultFileFlags, handleToFd, openFd)
import System.Posix.Unistd (fileSynchronise)
import System.Process (readProcessWithExitCode)

data Repository = Repository
  { root :: !FilePath,
    private :: !FilePath,
    input :: !FilePath
  }

data Binding = Binding
  { path :: !FilePath,
    endpoint :: !Text,
    publication :: !Text,
    current :: !(Maybe Text)
  }
  deriving stock (Eq, Generic)
  deriving anyclass (FromJSON, ToJSON)

data Intent = Intent
  { digest :: !Text,
    title :: !Text,
    message :: !(Maybe Text),
    expected :: !(Maybe CurrentPrecondition),
    setCurrent :: !Bool,
    association :: !(Maybe AssociationRequest),
    collection :: !(Maybe Text)
  }
  deriving stock (Eq, Generic)
  deriving anyclass (FromJSON, ToJSON)

data Pending = Pending
  { path :: !FilePath,
    endpoint :: !Text,
    subject :: !Text,
    publication :: !Text,
    base :: !(Maybe Binding),
    createKey :: !(Maybe Text),
    publishKey :: !Text,
    intent :: !Intent,
    upload :: !(Maybe Text)
  }
  deriving stock (Generic)
  deriving anyclass (FromJSON, ToJSON)

newtype Versioned a = Versioned [a]

instance (FromJSON a) => FromJSON (Versioned a) where
  parseJSON = withObject "Hanmoto repository state" $ \value -> do
    version <- value .: "version"
    unless (version == (1 :: Int)) (fail "Unsupported repository state version")
    Versioned <$> value .: "publications"

instance (ToJSON a) => ToJSON (Versioned a) where
  toJSON (Versioned entries) = object ["version" .= (1 :: Int), "publications" .= entries]

findWorktree :: IO (Maybe (FilePath, FilePath))
findWorktree = do
  discovered <- try @IOException (readProcessWithExitCode "git" ["rev-parse", "--show-toplevel", "--absolute-git-dir"] "")
  pure $ case discovered of
    Right (ExitSuccess, result, _)
      | [root, metadata] <- lines result,
        isAbsolute root,
        isAbsolute metadata ->
          Just (root, metadata)
    _ -> Nothing

findRepository :: FilePath -> IO (Maybe Repository)
findRepository source =
  findWorktree >>= \case
    Nothing -> pure Nothing
    Just (root, metadata) -> do
      canonicalRoot <- canonicalizePath root
      canonicalSource <- canonicalizePath source
      let relative = makeRelative canonicalRoot canonicalSource
      pure $
        if relativePath relative
          then Just (Repository canonicalRoot (metadata </> "hanmoto") relative)
          else Nothing

withRepository :: Repository -> IO a -> IO a
withRepository repo action = do
  privateDirectory repo.private
  withLocalLock (repo.private </> "publish.lock") action

publicationMapping :: FilePath -> FilePath
publicationMapping root = root </> "hanmoto.publications.json"

pendingFile :: Repository -> FilePath
pendingFile repo = repo.private </> "pending.json"

readBindings :: Repository -> IO [Binding]
readBindings repo = do
  entries <- readVersioned (publicationMapping repo.root)
  unless (unique bindingKey entries && all validBinding entries) $
    throwIO (userError "Invalid paths, publication identities, revisions or duplicate entries in hanmoto.publications.json.")
  pure entries

readPending :: Repository -> IO [Pending]
readPending repo = do
  entries <- readVersioned (pendingFile repo)
  unless (unique pendingKey entries && all validPending entries) $
    throwIO (userError "Invalid Hanmoto pending publication state.")
  pure entries
  where
    validPending item =
      relativePath item.path
        && validPublication item.publication
        && canonicalEndpoint item.endpoint
        && not (Text.null item.subject)
        && validOperation item.publishKey
        && maybe True validOperation item.createKey
        && maybe True (\base -> validBinding base && bindingKey base == pendingKey item && base.publication == item.publication) item.base
        && maybe True (isRight . KindID.parseText @"upload") item.upload

validBinding :: Binding -> Bool
validBinding entry =
  relativePath entry.path
    && canonicalEndpoint entry.endpoint
    && validPublication entry.publication
    && maybe True (isRight . parseRevisionId) entry.current

relativePath :: FilePath -> Bool
relativePath path =
  not (null path)
    && isRelative path
    && path == normalise path
    && ".." `notElem` splitDirectories path
    && ".git" `notElem` splitDirectories path
    && all (>= ' ') path

validPublication :: Text -> Bool
validPublication = isRight . KindID.parseText @"pub"

validOperation :: Text -> Bool
validOperation = isJust . operationKey

unique :: (Ord key) => (a -> key) -> [a] -> Bool
unique key entries = Set.size (Set.fromList (map key entries)) == length entries

bindingKey :: Binding -> (FilePath, Text)
bindingKey binding = (binding.path, binding.endpoint)

pendingKey :: Pending -> (FilePath, Text)
pendingKey pending = (pending.path, pending.endpoint)

savePending :: Repository -> Pending -> IO ()
savePending repo item = do
  entries <- readPending repo
  writeVersioned (pendingFile repo) (sortOn pendingKey (item : filter ((/= pendingKey item) . pendingKey) entries))

removePending :: Repository -> Pending -> IO ()
removePending repo item = do
  entries <- readPending repo
  writeVersioned (pendingFile repo) (filter ((/= pendingKey item) . pendingKey) entries)

finishPending :: Repository -> Pending -> Maybe Text -> IO ()
finishPending repo pending current = do
  entries <- readBindings repo
  let key = pendingKey pending
      final = Binding pending.path pending.endpoint pending.publication current
      previous = case filter ((== key) . bindingKey) entries of
        [] -> Nothing
        entry : _ -> Just entry
  unless (validBinding final) $
    throwIO (userError "Hanmoto returned an invalid current revision for this binding.")
  unless (previous == pending.base || previous == Just final) $
    throwIO (userError "The binding changed locally during publish. Keep the pending operation and reconcile the mapping.")
  when (previous /= Just final) $
    writeVersioned (publicationMapping repo.root) (sortOn bindingKey (final : filter ((/= key) . bindingKey) entries))
  removePending repo pending

readVersioned :: (FromJSON a) => FilePath -> IO [a]
readVersioned file =
  catchJust
    missing
    ( do
        status <- getSymbolicLinkStatus file
        unless (isRegularFile status) (throwIO (userError ("Expected a regular file at " <> file)))
        bytes <- Lazy.readFile file
        case eitherDecode bytes of
          Left _ -> throwIO (userError ("Invalid Hanmoto state in " <> file))
          Right (Versioned entries) -> pure entries
    )
    (\_ -> pure [])

writeVersioned :: (ToJSON a) => FilePath -> [a] -> IO ()
writeVersioned file entries =
  bracketOnError
    (openBinaryTempFile directory ".hanmoto-state")
    (\(temporary, handle) -> ignoreMissing (hClose handle) >> ignoreMissing (removeFile temporary))
    $ \(temporary, handle) -> do
      Lazy.hPut handle (encode (Versioned entries) <> "\n")
      hFlush handle
      bracket (handleToFd handle) closeFd fileSynchronise
      renameFile temporary file
      bracket (openFd directory ReadOnly defaultFileFlags) closeFd fileSynchronise
  where
    directory = takeDirectory file
    ignoreMissing action = catchJust missing action (const (pure ()))

missing :: IOException -> Maybe ()
missing problem = if isDoesNotExistError problem then Just () else Nothing
