module Hanmoto.Publication.Manifest
  ( RelativePath,
    relativePath,
    pathText,
    Sha256,
    sha256,
    digestText,
    hashBytes,
    ByteSize,
    byteSize,
    sizeBytes,
    MediaType,
    mediaType,
    mediaTypeText,
    ManifestFile (..),
    Manifest,
    entryPath,
    manifestFiles,
    ManifestLimits (..),
    defaultManifestLimits,
    ManifestError (..),
    makeManifest,
    checkLimits,
    encodeManifest,
    decodeManifest,
    decodeCanonicalManifest,
    manifestDigest,
  )
where

import Control.Monad (foldM, unless, when)
import Crypto.Hash (Digest, SHA256, hashlazy)
import Data.Aeson ((.:), (.:?), (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Encoding qualified as Encoding
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString.Lazy qualified as Bytes
import Data.Char (isAscii, isAsciiLower, isControl, isDigit, toLower)
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Normalize (NormalizationMode (NFC), normalize)
import Data.Word (Word64)

newtype RelativePath = RelativePath Text
  deriving stock (Eq, Ord, Show)

relativePath :: Text -> Maybe RelativePath
relativePath input
  | Text.any (\character -> isControl character || character == '\\') path = Nothing
  | any (\segment -> segment == "" || segment == "." || segment == "..") (Text.splitOn "/" path) = Nothing
  | otherwise = Just (RelativePath path)
  where
    path = normalize NFC input

pathText :: RelativePath -> Text
pathText (RelativePath path) = path

newtype Sha256 = Sha256 Text
  deriving stock (Eq, Ord, Show)

sha256 :: Text -> Maybe Sha256
sha256 digest
  | Text.length digest == 64 && Text.all isHex digest = Just (Sha256 digest)
  | otherwise = Nothing
  where
    isHex character = isDigit character || character >= 'a' && character <= 'f'

digestText :: Sha256 -> Text
digestText (Sha256 digest) = digest

hashBytes :: Bytes.ByteString -> Sha256
hashBytes bytes = Sha256 (Text.pack (show (hashlazy bytes :: Digest SHA256)))

newtype ByteSize = ByteSize Word64
  deriving stock (Eq, Ord, Show)

byteSize :: Integer -> Maybe ByteSize
byteSize size
  | size >= 0 && size <= toInteger (maxBound :: Word64) = Just (ByteSize (fromInteger size))
  | otherwise = Nothing

sizeBytes :: ByteSize -> Word64
sizeBytes (ByteSize size) = size

newtype MediaType = MediaType Text
  deriving stock (Eq, Ord, Show)

mediaType :: Text -> Maybe MediaType
mediaType input
  | Text.all isAscii input,
    [mainType, subtype] <- Text.splitOn "/" mime,
    validToken mainType,
    validToken subtype =
      Just (MediaType mime)
  | otherwise = Nothing
  where
    mime = Text.map toLower input
    validToken token =
      not (Text.null token)
        && Text.all (\character -> isAsciiLower character || isDigit character || Text.any (== character) "!#$%&'+-.^`_|~") token

mediaTypeText :: MediaType -> Text
mediaTypeText (MediaType mime) = mime

data ManifestFile = ManifestFile
  { path :: !RelativePath,
    sha256Digest :: !Sha256,
    size :: !ByteSize,
    media :: !MediaType
  }
  deriving stock (Eq, Show)

data Manifest = Manifest !RelativePath ![ManifestFile]
  deriving stock (Eq, Show)

entryPath :: Manifest -> RelativePath
entryPath (Manifest entry _) = entry

manifestFiles :: Manifest -> [ManifestFile]
manifestFiles (Manifest _ files) = files

data ManifestLimits = ManifestLimits
  { maxFiles :: !Int,
    maxFileBytes :: !Word64,
    maxTotalBytes :: !Word64
  }
  deriving stock (Eq, Show)

defaultManifestLimits :: ManifestLimits
defaultManifestLimits = ManifestLimits 2_000 25_000_000 100_000_000

data ManifestError
  = DuplicatePath !RelativePath
  | MissingEntry !RelativePath
  | EntryIsNotHtml !RelativePath
  | TooManyFiles !Int
  | FileTooLarge !RelativePath !Word64
  | ManifestTooLarge !Word64
  deriving stock (Eq, Show)

makeManifest :: ManifestLimits -> Maybe RelativePath -> [ManifestFile] -> Either ManifestError Manifest
makeManifest limits entry files = do
  manifest <- assemble entry files
  checkLimits limits manifest
  pure manifest

assemble :: Maybe RelativePath -> [ManifestFile] -> Either ManifestError Manifest
assemble requestedEntry files = do
  index <- foldM insert Map.empty files
  entryFile <- maybe (Left (MissingEntry entry)) Right (Map.lookup entry index)
  unless (entryFile.media == MediaType "text/html") (Left (EntryIsNotHtml entry))
  pure (Manifest entry (Map.elems index))
  where
    entry = maybe (RelativePath "index.html") id requestedEntry
    insert index file
      | Map.member file.path index = Left (DuplicatePath file.path)
      | otherwise = Right (Map.insert file.path file index)

checkLimits :: ManifestLimits -> Manifest -> Either ManifestError ()
checkLimits limits (Manifest _ files) = do
  when (length files > limits.maxFiles) (Left (TooManyFiles limits.maxFiles))
  case find ((> limits.maxFileBytes) . sizeBytes . (.size)) files of
    Just file -> Left (FileTooLarge file.path limits.maxFileBytes)
    Nothing -> pure ()
  -- Sum into an unbounded integer so two large sizes cannot wrap the total.
  let total = sum (map (toInteger . sizeBytes . (.size)) files)
  when (total > toInteger limits.maxTotalBytes) (Left (ManifestTooLarge limits.maxTotalBytes))

-- The key order and ascending path order are part of the digest contract.
encodeManifest :: Manifest -> Bytes.ByteString
encodeManifest (Manifest entry files) =
  Encoding.encodingToLazyByteString $
    Encoding.pairs $
      "entryPath" .= pathText entry
        <> Encoding.pair "files" (Encoding.list encodeFile files)
  where
    encodeFile file =
      Encoding.pairs $
        "mediaType" .= mediaTypeText file.media
          <> "path" .= pathText file.path
          <> "sha256" .= digestText file.sha256Digest
          <> "size" .= sizeBytes file.size

decodeManifest :: ManifestLimits -> Bytes.ByteString -> Either String Manifest
decodeManifest limits bytes = do
  manifest <- decodeStructure bytes
  either (Left . show) Right (checkLimits limits manifest)
  pure manifest

decodeCanonicalManifest :: Bytes.ByteString -> Either String Manifest
decodeCanonicalManifest bytes = do
  manifest <- decodeStructure bytes
  if encodeManifest manifest == bytes
    then Right manifest
    else Left "Stored manifest bytes are not canonical"

decodeStructure :: Bytes.ByteString -> Either String Manifest
decodeStructure bytes =
  Json.eitherDecode bytes >>= parseEither parseManifest
  where
    parseManifest = Json.withObject "manifest" $ \object -> do
      suppliedEntry <- object .:? "entryPath"
      entry <- traverse (decodeWith "invalid entry path" relativePath) suppliedEntry
      files <- object .: "files" >>= traverse parseFile
      either (fail . show) pure (assemble entry files)

    parseFile = Json.withObject "manifest file" $ \object ->
      ManifestFile
        <$> (object .: "path" >>= decodeWith "invalid file path" relativePath)
        <*> (object .: "sha256" >>= decodeWith "invalid SHA-256 digest" sha256)
        <*> (object .: "size" >>= decodeWith "invalid file size" byteSize)
        <*> (object .: "mediaType" >>= decodeWith "invalid media type" mediaType)

    decodeWith :: String -> (a -> Maybe b) -> a -> Parser b
    decodeWith message parse value = maybe (fail message) pure (parse value)

manifestDigest :: Manifest -> Sha256
manifestDigest = hashBytes . encodeManifest
