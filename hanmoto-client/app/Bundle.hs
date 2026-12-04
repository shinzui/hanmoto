module Bundle
  ( Bundle (..),
    Asset (..),
    readBundle,
    streamAsset,
  )
where

import Control.Monad (forM, unless, when)
import Control.Monad.Except (ExceptT (..), runExceptT, throwError)
import Control.Monad.IO.Class (liftIO)
import Data.ByteString.Lazy qualified as Lazy
import Data.List (isPrefixOf, sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Api.Publication (ManifestDraft (..), ManifestEntry (..), UploadBytes (..))
import Hanmoto.Publication.Manifest qualified as Manifest
import Servant.API (SourceIO)
import Servant.Types.SourceT qualified as Source
import System.Directory (canonicalizePath, listDirectory)
import System.FilePath (isRelative, makeRelative, splitDirectories, takeExtension, takeFileName, (</>))
import System.IO (IOMode (ReadMode), hFileSize, withBinaryFile)
import System.Posix.Files (getFileStatus, isDirectory, isRegularFile)

data Bundle = Bundle
  { manifest :: !ManifestDraft,
    digest :: !Text,
    assets :: !(Map Text Asset)
  }

data Asset = Asset
  { path :: !FilePath,
    entry :: !Manifest.ManifestFile
  }

readBundle :: Maybe FilePath -> FilePath -> IO (Either Text Bundle)
readBundle repository input = runExceptT $ do
  root <- liftIO (canonicalizePath input)
  status <- liftIO (getFileStatus root)
  (entryPath, paths) <-
    if isDirectory status
      then (Nothing,) <$> walk repository root Set.empty "" root
      else do
        unless (isRegularFile status && html root) (throwError "The input must be an HTML file or directory")
        let entry = takeFileName input
        pure (Just entry, [(entry, root)])
  let limits = Manifest.defaultManifestLimits
  when (length paths > limits.maxFiles) (throwError ("max_files exceeded. Maximum " <> showText limits.maxFiles))
  requestedEntry <- traverse (parsePath . Text.pack) entryPath
  files <- forM paths (loadAsset limits)
  manifest <- case Manifest.makeManifest limits requestedEntry (map (.entry) files) of
    Right valid -> pure valid
    Left (Manifest.ManifestTooLarge maximumBytes) -> throwError ("max_total_bytes exceeded. Maximum " <> showText maximumBytes)
    Left failure -> throwError (showText failure)
  let draft = ManifestDraft (Just (Manifest.pathText (Manifest.entryPath manifest))) (map wireFile (Manifest.manifestFiles manifest))
      assets = Map.fromList [(Manifest.digestText asset.entry.sha256Digest, asset) | asset <- files]
  pure (Bundle draft (Manifest.digestText (Manifest.manifestDigest manifest)) assets)

walk :: Maybe FilePath -> FilePath -> Set.Set FilePath -> FilePath -> FilePath -> ExceptT Text IO [(FilePath, FilePath)]
walk repository root ancestors relative path = do
  canonical <- liftIO (canonicalizePath path)
  let inside = makeRelative root canonical
  unless (isRelative inside && take 1 (splitDirectories inside) /= [".."]) $
    throwError ("Asset escapes the input directory at " <> Text.pack relative)
  let metadata = ".git" `elem` splitDirectories inside
      stateFile = case repository of
        Just worktree -> case splitDirectories (makeRelative worktree canonical) of
          [name] -> name == "hanmoto.publications.json" || ".hanmoto-state" `isPrefixOf` name
          _ -> False
        Nothing -> False
  if metadata || stateFile
    then pure []
    else do
      status <- liftIO (getFileStatus canonical)
      if isDirectory status
        then do
          when (Set.member canonical ancestors) (throwError ("Directory cycle at " <> Text.pack relative))
          names <- sort <$> liftIO (listDirectory canonical)
          concat <$> traverse (\name -> walk repository root (Set.insert canonical ancestors) (relative </> name) (canonical </> name)) (filter (/= ".git") names)
        else
          if isRegularFile status
            then pure [(relative, canonical)]
            else throwError ("Expected a regular asset at " <> Text.pack relative)

loadAsset :: Manifest.ManifestLimits -> (FilePath, FilePath) -> ExceptT Text IO Asset
loadAsset limits (relative, canonical) = do
  path <- parsePath (Text.pack relative)
  media <- maybe (throwError "Could not determine asset media type") pure (Manifest.mediaType (mediaFor relative))
  (bytes, digest) <- ExceptT $ withBinaryFile canonical ReadMode $ \handle -> do
    size <- hFileSize handle
    if size > toInteger limits.maxFileBytes
      then pure (Left ("max_file_bytes exceeded at " <> Manifest.pathText path <> ". Maximum " <> showText limits.maxFileBytes))
      else do
        content <- Lazy.hGet handle (fromInteger size)
        case Manifest.byteSize (toInteger (Lazy.length content)) of
          Just bytes
            | toInteger (Manifest.sizeBytes bytes) == size ->
                let !digest = Manifest.hashBytes content in pure (Right (bytes, digest))
          _ -> pure (Left ("The asset changed while reading " <> Manifest.pathText path))
  pure (Asset canonical (Manifest.ManifestFile path digest bytes media))

parsePath :: Text -> ExceptT Text IO Manifest.RelativePath
parsePath path = maybe (throwError ("Invalid asset path " <> path)) pure (Manifest.relativePath path)

wireFile :: Manifest.ManifestFile -> ManifestEntry
wireFile file =
  ManifestEntry
    (Manifest.pathText file.path)
    (Manifest.digestText file.sha256Digest)
    (Manifest.sizeBytes file.size)
    (Manifest.mediaTypeText file.media)

mediaFor :: FilePath -> Text
mediaFor path = case Text.toLower (Text.pack (takeExtension path)) of
  ".html" -> "text/html"
  ".htm" -> "text/html"
  ".css" -> "text/css"
  ".js" -> "text/javascript"
  ".mjs" -> "text/javascript"
  ".json" -> "application/json"
  ".svg" -> "image/svg+xml"
  ".png" -> "image/png"
  ".jpg" -> "image/jpeg"
  ".jpeg" -> "image/jpeg"
  ".gif" -> "image/gif"
  ".webp" -> "image/webp"
  ".avif" -> "image/avif"
  ".woff" -> "font/woff"
  ".woff2" -> "font/woff2"
  ".txt" -> "text/plain"
  ".wasm" -> "application/wasm"
  _ -> "application/octet-stream"

html :: FilePath -> Bool
html path = mediaFor path == "text/html"

streamAsset :: Asset -> SourceIO UploadBytes
streamAsset asset = UploadBytes <$> Source.readFile asset.path

showText :: (Show a) => a -> Text
showText = Text.pack . show
