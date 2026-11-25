module Main (main) where

import Control.Concurrent.Async (concurrently)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.Either (isRight)
import Data.IORef (atomicModifyIORef', newIORef)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Hanmoto.Publication.Identity (newRevisionId)
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Storage
import Hanmoto.Publication.Storage.Filesystem
import System.IO.Temp (withSystemTempDirectory)
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main =
  defaultMain $
    testGroup
      "filesystem object storage"
      [ testCase "stage, verify, promote and stream a manifest's declared bytes" $
          withLocal $ \reader writer -> do
            file <- entry "<p>Hanmoto</p>" "text/html"
            manifest <- requireRight (makeManifest defaultManifestLimits Nothing [file])
            upload <- KindID.genKindID @"upload"
            publication <- KindID.genKindID @"pub"
            revision <- newRevisionId
            let key = stagingKey upload file.sha256Digest
                destination = blobKey file.sha256Digest
            reader.inspectObject destination >>= (@?= Left (MissingObject destination))
            staged <- create writer key "<p>Hanmoto</p>" >>= requireRight
            blob <- verifyAndPromote reader writer upload file staged.generation >>= requireRight
            verifyAndPromote reader writer upload file staged.generation >>= (@?= Right blob)
            writer.deleteObject key staged.generation >>= (@?= Right True)
            readBlob reader file.sha256Digest (const readContents) >>= (@?= Right "<p>Hanmoto</p>")
            writer.listBlobs >>= (@?= Right [(file.sha256Digest, blob)])
            committed <- writeManifest writer 1_000 publication revision manifest >>= requireRight
            readManifest reader 1_000 publication revision >>= (@?= Right (committed, manifest))
            let manifestObject = manifestKey publication revision
            writeManifest writer 1_000 publication revision manifest >>= (@?= Left (AlreadyExists manifestObject))
            readManifest reader 1 publication revision >>= (@?= Left (ObjectTooLarge manifestObject 1)),
        testCase "a stale generation cannot verify, replace or delete a live object" $
          withLocal $ \reader writer -> do
            upload <- KindID.genKindID @"upload"
            file <- entry "one" "text/html"
            let key = stagingKey upload file.sha256Digest
            original <- create writer key "one" >>= requireRight
            writer.deleteObject key original.generation >>= (@?= Right True)
            writer.deleteObject key original.generation >>= (@?= Right False)
            replacement <- create writer key "one" >>= requireRight
            assertBool "generation changed" (original.generation /= replacement.generation)
            verifyAndPromote reader writer upload file original.generation >>= (@?= Left (GenerationChanged key))
            writer.deleteObject key original.generation >>= (@?= Left (GenerationChanged key))
            reader.inspectObject key >>= (@?= Right replacement),
        testCase "invalid size, digest and media type block promotion" $
          withLocal $ \reader writer -> do
            upload <- KindID.genKindID @"upload"
            file <- entry "one" "text/html"
            let key = stagingKey upload file.sha256Digest
            badSize <- create writer key "four" >>= requireRight
            verifyAndPromote reader writer upload file badSize.generation >>= (@?= Left (SizeMismatch file.path))
            writer.deleteObject key badSize.generation >>= (@?= Right True)
            badDigest <- create writer key "two" >>= requireRight
            verifyAndPromote reader writer upload file badDigest.generation >>= (@?= Left (DigestMismatch file.path))
            png <- entry "\x7f\&ELF" "image/png"
            executables <- create writer (stagingKey upload png.sha256Digest) "\x7f\&ELF" >>= requireRight
            verifyAndPromote reader writer upload png executables.generation >>= (@?= Left (MediaMismatch png.path png.media))
            writer.listBlobs >>= (@?= Right []),
        testCase "a streamed size cap or racing upload never replaces the winning object" $
          withLocal $ \reader writer -> do
            upload <- KindID.genKindID @"upload"
            file <- entry "one" "text/html"
            let key = stagingKey upload file.sha256Digest
            source <- body "too long"
            writer.createObject key 2 source >>= (@?= Left (ObjectTooLarge key 2))
            reader.inspectObject key >>= (@?= Left (MissingObject key))
            (left, right) <- concurrently (create writer key "one") (create writer key "two")
            assertBool "exactly one atomic creation wins" (isRight left /= isRight right)
            let expected = if isRight left then "one" else "two"
            withObject reader key Nothing (const readContents) >>= (@?= Right expected)
      ]

withLocal :: (ObjectReader -> ObjectWriter -> IO a) -> IO a
withLocal action = withSystemTempDirectory "hanmoto-object-store" $ \root ->
  action (filesystemReader root) (filesystemWriter root)

entry :: ByteString -> Text -> IO ManifestFile
entry content declared = do
  path <- requireJust (relativePath "index.html")
  bytes <- requireJust (byteSize (toInteger (Bytes.length content)))
  mime <- requireJust (mediaType declared)
  pure (ManifestFile path (hashBytes (Lazy.fromStrict content)) bytes mime)

create :: ObjectWriter -> ObjectKey -> ByteString -> IO (Either StorageFailure ObjectInfo)
create writer key bytes = body bytes >>= writer.createObject key 1_000

body :: ByteString -> IO BodyReader
body bytes = do
  state <- newIORef bytes
  pure (atomicModifyIORef' state $ \remaining -> let (next, rest) = Bytes.splitAt 3 remaining in (rest, next))

readContents :: BodyReader -> IO ByteString
readContents source = do
  part <- source
  if Bytes.null part then pure Bytes.empty else (part <>) <$> readContents source

requireJust :: Maybe a -> IO a
requireJust = maybe (assertFailure "Expected a fixture value") pure

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure
