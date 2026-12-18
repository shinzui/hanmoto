module Hanmoto.Publication.Storage
  ( UploadId,
    ObjectKey,
    objectKeyText,
    blobKey,
    manifestKey,
    thumbnailKey,
    legacyThumbnailKey,
    stagingKey,
    Generation (..),
    ObjectInfo (..),
    BodyReader,
    StorageFailure (..),
    ObjectReader (..),
    withObject,
    readBounded,
    ObjectWriter (..),
    readManifest,
    readBlob,
    writeManifest,
    verifyAndPromote,
    verifyStoredFile,
  )
where

import Crypto.Hash (Context, Digest, SHA256, hashFinalize, hashInit, hashUpdate)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (atomicModifyIORef', newIORef)
import Data.KindID (KindID)
import Data.KindID qualified as KindID
import Data.List (find)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word64)
import Hanmoto.Publication.Identity (PublicationId, RevisionId, revisionIdText)
import Hanmoto.Publication.Manifest

type UploadId = KindID "upload"

newtype ObjectKey = ObjectKey Text
  deriving stock (Eq, Ord, Show)

objectKeyText :: ObjectKey -> Text
objectKeyText (ObjectKey value) = value

blobKey :: Sha256 -> ObjectKey
blobKey digest = ObjectKey ("blobs/sha256/" <> digestText digest)

manifestKey :: PublicationId -> RevisionId -> ObjectKey
manifestKey publication revision =
  ObjectKey ("manifests/" <> KindID.toText publication <> "/" <> revisionIdText revision <> ".json")

thumbnailKey :: PublicationId -> RevisionId -> ObjectKey
thumbnailKey publication revision = thumbnailObjectKey publication revision ".1920x1200.webp"

legacyThumbnailKey :: PublicationId -> RevisionId -> ObjectKey
legacyThumbnailKey publication revision = thumbnailObjectKey publication revision ".webp"

thumbnailObjectKey :: PublicationId -> RevisionId -> Text -> ObjectKey
thumbnailObjectKey publication revision suffix =
  ObjectKey ("thumbnails/" <> KindID.toText publication <> "/" <> revisionIdText revision <> suffix)

stagingKey :: UploadId -> Sha256 -> ObjectKey
stagingKey upload digest =
  ObjectKey ("staging/" <> KindID.toText upload <> "/" <> digestText digest)

newtype Generation = Generation Text
  deriving stock (Eq, Show)

data ObjectInfo = ObjectInfo
  { generation :: !Generation,
    bytes :: !Word64
  }
  deriving stock (Eq, Show)

-- An empty chunk marks EOF. The source remains valid only during its callback.
type BodyReader = IO ByteString

data StorageFailure
  = MissingObject !ObjectKey
  | AlreadyExists !ObjectKey
  | GenerationChanged !ObjectKey
  | UnavailableObject !ObjectKey
  | InvalidStoredObject !ObjectKey
  | InventoryUnavailable
  | ObjectTooLarge !ObjectKey !Word64
  | SizeMismatch !RelativePath
  | DigestMismatch !RelativePath
  | MediaMismatch !RelativePath !MediaType
  deriving stock (Eq, Show)

data ObjectReader = ObjectReader
  { inspectObject :: ObjectKey -> IO (Either StorageFailure ObjectInfo),
    openObject ::
      forall a.
      ObjectKey ->
      Maybe Generation ->
      (ObjectInfo -> BodyReader -> IO a) ->
      IO (Either StorageFailure a)
  }

withObject ::
  ObjectReader ->
  ObjectKey ->
  Maybe Generation ->
  (ObjectInfo -> BodyReader -> IO a) ->
  IO (Either StorageFailure a)
withObject ObjectReader {openObject} = openObject

data ObjectWriter = ObjectWriter
  { createObject :: ObjectKey -> Word64 -> BodyReader -> IO (Either StorageFailure ObjectInfo),
    copyObjectIfAbsent :: ObjectKey -> Generation -> ObjectKey -> IO (Either StorageFailure ObjectInfo),
    deleteObject :: ObjectKey -> Generation -> IO (Either StorageFailure Bool),
    listBlobs :: IO (Either StorageFailure [(Sha256, ObjectInfo)])
  }

readManifest ::
  ObjectReader -> Word64 -> PublicationId -> RevisionId -> IO (Either StorageFailure (ObjectInfo, Manifest))
readManifest reader maxBytes publication revision =
  fmap (>>= id) $
    withObject reader key Nothing $ \info chunk ->
      if info.bytes > maxBytes
        then pure (Left (ObjectTooLarge key maxBytes))
        else do
          bytes <- readBounded key maxBytes chunk
          pure $ do
            body <- bytes
            parsed <- either (const (Left (InvalidStoredObject key))) Right (decodeCanonicalManifest body)
            pure (info, parsed)
  where
    key = manifestKey publication revision

readBlob ::
  ObjectReader -> Sha256 -> (ObjectInfo -> BodyReader -> IO a) -> IO (Either StorageFailure a)
readBlob reader digest = withObject reader (blobKey digest) Nothing

writeManifest ::
  ObjectWriter ->
  Word64 ->
  PublicationId ->
  RevisionId ->
  Manifest ->
  IO (Either StorageFailure ObjectInfo)
writeManifest writer maxBytes publication revision manifest = do
  source <- toBodyReader (Lazy.toChunks (encodeManifest manifest))
  writer.createObject (manifestKey publication revision) maxBytes source

verifyAndPromote ::
  ObjectReader ->
  ObjectWriter ->
  UploadId ->
  ManifestFile ->
  Generation ->
  IO (Either StorageFailure ObjectInfo)
verifyAndPromote reader writer upload file generation = do
  verified <- verifyStoredFile reader source (Just generation) file
  case verified of
    Left failure -> pure (Left failure)
    Right () -> do
      result <- writer.copyObjectIfAbsent source generation destination
      case result of
        Left (AlreadyExists _) -> do
          existing <- reader.inspectObject destination
          pure $ do
            info <- existing
            if info.bytes == sizeBytes file.size
              then Right info
              else Left (InvalidStoredObject destination)
        other -> pure other
  where
    source = stagingKey upload file.sha256Digest
    destination = blobKey file.sha256Digest

verifyStoredFile ::
  ObjectReader -> ObjectKey -> Maybe Generation -> ManifestFile -> IO (Either StorageFailure ())
verifyStoredFile reader key expected file =
  fmap (>>= id) $
    withObject reader key expected $ \info chunk ->
      if info.bytes /= sizeBytes file.size
        then pure (Left (SizeMismatch file.path))
        else verifyBytes file chunk

verifyBytes :: ManifestFile -> BodyReader -> IO (Either StorageFailure ())
verifyBytes file chunk = go 0 Bytes.empty hashInit
  where
    declaredBytes = toInteger (sizeBytes file.size)
    go :: Integer -> ByteString -> Context SHA256 -> IO (Either StorageFailure ())
    go count prefix context = do
      bytes <- chunk
      let next = count + toInteger (Bytes.length bytes)
      if Bytes.null bytes
        then pure $ do
          if count == declaredBytes then Right () else Left (SizeMismatch file.path)
          if digestText file.sha256Digest == digest context then Right () else Left (DigestMismatch file.path)
          if matchesMedia file.media prefix then Right () else Left (MediaMismatch file.path file.media)
        else
          if next > declaredBytes
            then pure (Left (SizeMismatch file.path))
            else
              let selected = Bytes.take (512 - Bytes.length prefix) bytes
                  updated = hashUpdate context bytes
               in updated `seq` go next (prefix <> selected) updated
    digest context = Text.pack (show (hashFinalize context :: Digest SHA256))

matchesMedia :: MediaType -> ByteString -> Bool
matchesMedia media bytes
  | declared == "application/octet-stream" = True
  | Just observed <- find (\(_, signature) -> signature `Bytes.isPrefixOf` bytes) signatures =
      declared == fst observed
  | declared `elem` map fst signatures = False
  | "text/" `Text.isPrefixOf` declared = not (Bytes.elem 0 bytes)
  | otherwise = True
  where
    declared = mediaTypeText media
    signatures =
      [ ("image/png", "\x89PNG\r\n\x1a\n"),
        ("image/gif", "GIF87a"),
        ("image/gif", "GIF89a"),
        ("image/jpeg", "\xff\xd8\xff"),
        ("application/pdf", "%PDF-"),
        ("application/wasm", "\0asm"),
        ("application/x-elf", "\x7f\&ELF"),
        ("font/woff", "wOFF"),
        ("font/woff2", "wOF2")
      ]

readBounded :: ObjectKey -> Word64 -> BodyReader -> IO (Either StorageFailure Lazy.ByteString)
readBounded key maximumBytes source = go 0 []
  where
    go count chunks = do
      bytes <- source
      let next = count + toInteger (Bytes.length bytes)
      if Bytes.null bytes
        then pure (Right (Lazy.fromChunks (reverse chunks)))
        else
          if next > toInteger maximumBytes
            then pure (Left (ObjectTooLarge key maximumBytes))
            else go next (bytes : chunks)

toBodyReader :: [ByteString] -> IO BodyReader
toBodyReader chunks = do
  state <- newIORef chunks
  pure $ atomicModifyIORef' state $ \case
    [] -> ([], Bytes.empty)
    next : rest -> (rest, next)
