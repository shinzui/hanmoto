{-# LANGUAGE OverloadedLabels #-}

module Hanmoto.Publication.Storage.Gcs
  ( GcsEnvironment,
    GcsReadEnvironment,
    gcsReader,
    gcsWriter,
  )
where

import Control.Exception (IOException, catch)
import Control.Lens ((.~), (?~))
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Resource (runInternalState, runResourceT, withInternalState)
import Data.ByteString qualified as Bytes
import Data.Function ((&))
import Data.Generics.Labels ()
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Int (Int64)
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Publication.Manifest (Sha256, sha256)
import Hanmoto.Publication.Storage
import Network.HTTP.Media ((//))
import Network.HTTP.Types.Status (statusCode)
import Streamly.Data.Stream qualified as Stream
import System.IO (hClose)
import System.IO.Temp (withSystemTempFile)
import Text.Read (readMaybe)
import Unkai qualified
import Unkai.Storage qualified as Storage

type GcsEnvironment = Unkai.Env '[Storage.CloudPlatform'FullControl]

type GcsReadEnvironment = Unkai.Env '[Storage.Devstorage'ReadOnly]

gcsReader :: (Unkai.AllowRequest Storage.StorageObjectsGet scopes) => Unkai.Env scopes -> Text -> ObjectReader
gcsReader environment bucket =
  ObjectReader
    { inspectObject = inspect,
      openObject = open
    }
  where
    request key = Storage.newStorageObjectsGet bucket (objectKeyText key)
    inspect key = do
      response <- runResourceT (Unkai.sendEither environment (request key))
      pure (either (Left . readError key) (objectInfo key) response)

    open :: ObjectKey -> Maybe Generation -> (ObjectInfo -> BodyReader -> IO a) -> IO (Either StorageFailure a)
    open key expected action = handleTransport key $ do
      lookedUp <- inspect key
      case lookedUp of
        Left failure -> pure (Left failure)
        Right info
          | Just wanted <- expected,
            info.generation /= wanted ->
              pure (Left (GenerationChanged key))
          | Just generation <- gcsGeneration info.generation ->
              runResourceT $ do
                response <- Unkai.downloadEither environment (request key & #ifGenerationMatch ?~ generation)
                case response of
                  Left failure -> pure (Left (readError key failure))
                  Right stream -> do
                    cursor <- liftIO (newIORef stream)
                    withInternalState $ \resources -> do
                      Right <$> action info (readChunk resources cursor)
          | otherwise -> pure (Left (InvalidStoredObject key))

    readChunk resources cursor = do
      remaining <- readIORef cursor
      next <- runInternalState (Stream.uncons remaining) resources
      case next of
        Nothing -> pure Bytes.empty
        Just (chunk, rest) -> do
          writeIORef cursor rest
          if Bytes.null chunk then readChunk resources cursor else pure chunk

gcsWriter :: GcsEnvironment -> Text -> ObjectWriter
gcsWriter environment bucket =
  ObjectWriter
    { createObject = create,
      copyObjectIfAbsent = copy,
      deleteObject = remove,
      listBlobs = listBlobs
    }
  where
    reader = gcsReader environment bucket
    create key cap source = handleTransport key $
      withSystemTempFile "hanmoto-gcs-upload" $ \path file -> do
        complete <- spool file 0
        case complete of
          Left failure -> pure (Left failure)
          Right () -> do
            hClose file
            media <- Unkai.sourceBody path
            let request =
                  Storage.newStorageObjectsInsert bucket (Storage.newObject & #name ?~ objectKeyText key)
                    & #ifGenerationMatch ?~ 0
            response <- runResourceT (Unkai.uploadEither environment request (media & Unkai.bodyContentType .~ "application" // "octet-stream"))
            pure (either (Left . createError key) (objectInfo key) response)
      where
        spool file count = do
          bytes <- source
          let next = count + toInteger (Bytes.length bytes)
          if Bytes.null bytes
            then pure (Right ())
            else
              if next > toInteger cap
                then pure (Left (ObjectTooLarge key cap))
                else Bytes.hPut file bytes >> spool file next

    copy source expected target = case gcsGeneration expected of
      Nothing -> pure (Left (InvalidStoredObject source))
      Just sourceGeneration ->
        let request =
              Storage.newStorageObjectsRewrite bucket (objectKeyText source) bucket (objectKeyText target) Storage.newObject
                & #ifSourceGenerationMatch ?~ sourceGeneration
                & #ifGenerationMatch ?~ 0
         in rewrite source expected target request Set.empty Nothing

    rewrite source expected target request seen token = do
      response <- runResourceT (Unkai.sendEither environment (request & #rewriteToken .~ token))
      case response of
        Right rewritten
          | rewritten.done == Just True ->
              pure (maybe (Left (InvalidStoredObject target)) (objectInfo target) rewritten.resource)
          | Just continuation <- rewritten.rewriteToken,
            Set.notMember continuation seen ->
              rewrite source expected target request (Set.insert continuation seen) (Just continuation)
          | otherwise -> pure (Left (InvalidStoredObject target))
        Left failure -> case errorStatus failure of
          Just 404 -> pure (Left (MissingObject source))
          Just 412 -> do
            current <- reader.inspectObject source
            pure $ case current of
              Right info
                | info.generation == expected -> Left (AlreadyExists target)
                | otherwise -> Left (GenerationChanged source)
              Left missing -> Left missing
          _ -> pure (Left (UnavailableObject target))

    remove key expected = case gcsGeneration expected of
      Nothing -> pure (Left (InvalidStoredObject key))
      Just generation -> do
        let request = Storage.newStorageObjectsDelete bucket (objectKeyText key) & #ifGenerationMatch ?~ generation
        response <- runResourceT (Unkai.sendEither environment request)
        pure $ case response of
          Right () -> Right True
          Left failure | errorStatus failure == Just 404 -> Right False
          Left failure -> Left (readError key failure)

    listBlobs = pages Set.empty Nothing []
    pages :: Set.Set Text -> Maybe Text -> [[(Sha256, ObjectInfo)]] -> IO (Either StorageFailure [(Sha256, ObjectInfo)])
    pages seen token previous = do
      let request =
            Storage.newStorageObjectsList bucket
              & #prefix ?~ "blobs/sha256/"
              & #pageToken .~ token
      response <- runResourceT (Unkai.sendEither environment request)
      case response of
        Left _ -> pure (Left InventoryUnavailable)
        Right page ->
          case traverse listedObject (fromMaybe [] page.items) of
            Left failure -> pure (Left failure)
            Right items -> case page.nextPageToken of
              Nothing -> pure (Right (concat (reverse (items : previous))))
              Just cursor
                | Set.notMember cursor seen -> pages (Set.insert cursor seen) (Just cursor) (items : previous)
                | otherwise -> pure (Left InventoryUnavailable)

listedObject :: Storage.Object -> Either StorageFailure (Sha256, ObjectInfo)
listedObject metadata = do
  digest <- maybe (Left InventoryUnavailable) Right (metadata.name >>= Text.stripPrefix "blobs/sha256/" >>= sha256)
  info <- objectInfo (blobKey digest) metadata
  pure (digest, info)

objectInfo :: ObjectKey -> Storage.Object -> Either StorageFailure ObjectInfo
objectInfo key metadata = case (metadata.generation, metadata.size) of
  (Just generation, Just bytes)
    | generation > 0 ->
        Right (ObjectInfo (Generation (Text.pack (show generation))) bytes)
  _ -> Left (InvalidStoredObject key)

gcsGeneration :: Generation -> Maybe Int64
gcsGeneration (Generation value) = do
  parsed <- readMaybe (Text.unpack value)
  if parsed > 0 then Just parsed else Nothing

readError :: ObjectKey -> Unkai.Error -> StorageFailure
readError key failure = case errorStatus failure of
  Just 404 -> MissingObject key
  Just 412 -> GenerationChanged key
  _ -> UnavailableObject key

createError :: ObjectKey -> Unkai.Error -> StorageFailure
createError key failure
  | errorStatus failure == Just 412 = AlreadyExists key
  | otherwise = readError key failure

errorStatus :: Unkai.Error -> Maybe Int
errorStatus (Unkai.ServiceError (Unkai.ServiceError' _ status _ _)) = Just (statusCode status)
errorStatus _ = Nothing

handleTransport :: ObjectKey -> IO (Either StorageFailure a) -> IO (Either StorageFailure a)
handleTransport key action =
  (action `catch` \(failure :: Unkai.Error) -> pure (Left (readError key failure)))
    `catch` \(_ :: IOException) -> pure (Left (UnavailableObject key))
