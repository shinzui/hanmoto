module Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter) where

import Control.Exception (IOException, bracket, catch, try)
import Data.ByteString qualified as Bytes
import Data.KindID qualified as KindID
import Data.List (sort)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Encoding
import Data.Word (Word64)
import Hanmoto.Publication.Manifest (Sha256, sha256)
import Hanmoto.Publication.Storage
import System.Directory (createDirectoryIfMissing, listDirectory, removeFile)
import System.FileLock (SharedExclusive (Exclusive), withFileLock)
import System.FilePath (takeDirectory, (</>))
import System.IO (Handle, IOMode (ReadMode), hClose, hFileSize, openBinaryTempFile, withBinaryFile)
import System.IO.Error (isAlreadyExistsError, isDoesNotExistError)
import System.Posix.Files (createLink)

filesystemReader :: FilePath -> ObjectReader
filesystemReader root =
  ObjectReader
    { inspectObject = \key -> withLocalObject root key Nothing (\info _ -> pure info),
      openObject = withLocalObject root
    }

filesystemWriter :: FilePath -> ObjectWriter
filesystemWriter root =
  ObjectWriter
    { createObject = createLocalObject root,
      copyObjectIfAbsent = copyIfAbsent root,
      deleteObject = deleteLocalObject root,
      listBlobs = listLocalBlobs root
    }

withLocalObject ::
  FilePath ->
  ObjectKey ->
  Maybe Generation ->
  (ObjectInfo -> BodyReader -> IO a) ->
  IO (Either StorageFailure a)
withLocalObject root key expected action =
  handleStorage key $
    withBinaryFile (pathFor root key) ReadMode $ \file -> do
      info <- readInfo key file
      case info of
        Left failure -> pure (Left failure)
        Right object
          | Just generation <- expected,
            generation /= object.generation ->
              pure (Left (GenerationChanged key))
          | otherwise -> Right <$> action object (Bytes.hGetSome file 65_536)

-- The fixed header lives in the same immutable inode as the object's payload.
-- A hard link publishes both atomically. The reader never returns header bytes.
headerBytes :: Int
headerBytes = 34

readInfo :: ObjectKey -> Handle -> IO (Either StorageFailure ObjectInfo)
readInfo key file = do
  header <- Bytes.hGet file headerBytes
  totalSize <- hFileSize file
  let payloadSize = totalSize - toInteger headerBytes
  pure $ case Encoding.decodeUtf8' (Bytes.take (headerBytes - 1) header) of
    Right value
      | Bytes.length header == headerBytes,
        Bytes.last header == 10,
        Right _ <- KindID.parseText @"object" value,
        payloadSize >= 0,
        payloadSize <= toInteger (maxBound :: Word64) ->
          Right (ObjectInfo (Generation value) (fromInteger payloadSize))
    _ -> Left (InvalidStoredObject key)

createLocalObject :: FilePath -> ObjectKey -> Word64 -> BodyReader -> IO (Either StorageFailure ObjectInfo)
createLocalObject root key maximumBytes source = handleStorage key $ do
  let destination = pathFor root key
      directory = takeDirectory destination
  createDirectoryIfMissing True directory
  generation <- KindID.toText <$> KindID.genKindID @"object"
  bracket (openBinaryTempFile directory ".hanmoto-upload") cleanup $ \(temporary, file) -> do
    Bytes.hPut file (Encoding.encodeUtf8 generation <> "\n")
    result <- writeChunks file 0
    case result of
      Left failure -> pure (Left failure)
      Right count -> do
        hClose file
        createLink temporary destination
        pure (Right (ObjectInfo (Generation generation) (fromInteger count)))
  where
    writeChunks file count = do
      chunk <- source
      let next = count + toInteger (Bytes.length chunk)
      if Bytes.null chunk
        then pure (Right count)
        else
          if next > toInteger maximumBytes
            then pure (Left (ObjectTooLarge key maximumBytes))
            else Bytes.hPut file chunk >> writeChunks file next

    cleanup (temporary, file) = do
      hClose file `catch` ignoreCleanupError
      removeFile temporary `catch` ignoreCleanupError

    ignoreCleanupError :: IOException -> IO ()
    ignoreCleanupError _ = pure ()

copyIfAbsent ::
  FilePath -> ObjectKey -> Generation -> ObjectKey -> IO (Either StorageFailure ObjectInfo)
copyIfAbsent root source expected destination = handleStorage destination $
  withObjectLock root source $ do
    sourceInfo <- withLocalObject root source (Just expected) (\info _ -> pure info)
    case sourceInfo of
      Left failure -> pure (Left failure)
      Right info -> do
        let path = pathFor root destination
        createDirectoryIfMissing True (takeDirectory path)
        createLink (pathFor root source) path
        pure (Right info)

deleteLocalObject :: FilePath -> ObjectKey -> Generation -> IO (Either StorageFailure Bool)
deleteLocalObject root key expected = handleStorage key $
  withObjectLock root key $ do
    result <- withLocalObject root key (Just expected) (\_ _ -> pure ())
    case result of
      Left (MissingObject _) -> pure (Right False)
      Left failure -> pure (Left failure)
      Right () -> removeFile (pathFor root key) >> pure (Right True)

withObjectLock :: FilePath -> ObjectKey -> IO a -> IO a
withObjectLock root key action = do
  -- Keep each lock inode available between callers so every process shares it.
  let lockFile = root </> "locks" </> Text.unpack (objectKeyText key)
  createDirectoryIfMissing True (takeDirectory lockFile)
  withFileLock lockFile Exclusive (const action)

listLocalBlobs :: FilePath -> IO (Either StorageFailure [(Sha256, ObjectInfo)])
listLocalBlobs root = do
  entries <- try (listDirectory (root </> "blobs" </> "sha256"))
  case entries of
    Left exception
      | isDoesNotExistError exception -> pure (Right [])
      | otherwise -> pure (Left InventoryUnavailable)
    Right paths -> collect [] (sort paths)
  where
    collect found [] = pure (Right (reverse found))
    collect found (path : rest) = case sha256 (Text.pack path) of
      Nothing -> collect found rest
      Just digest -> do
        result <- withLocalObject root (blobKey digest) Nothing (\info _ -> pure info)
        case result of
          Left (MissingObject _) -> collect found rest
          Left failure -> pure (Left failure)
          Right info -> collect ((digest, info) : found) rest

pathFor :: FilePath -> ObjectKey -> FilePath
pathFor root key = root </> Text.unpack (objectKeyText key)

handleStorage :: ObjectKey -> IO (Either StorageFailure a) -> IO (Either StorageFailure a)
handleStorage key action = action `catch` handle
  where
    handle :: IOException -> IO (Either StorageFailure a)
    handle exception
      | isDoesNotExistError exception = pure (Left (MissingObject key))
      | isAlreadyExistsError exception = pure (Left (AlreadyExists key))
      | otherwise = pure (Left (UnavailableObject key))
