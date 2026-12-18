module Main (main) where

import Control.Concurrent.Async (concurrently)
import Control.Exception (IOException, throwIO, try)
import Control.Monad ((>=>))
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.Either (isLeft)
import Data.IORef (atomicModifyIORef', newIORef)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (addUTCTime, getCurrentTime)
import Effectful (Eff)
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Identity (PublicationId)
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Revision
import Hanmoto.Publication.Storage
import Hanmoto.Publication.Storage.Filesystem
import Hanmoto.Publication.Storage.Publish
import Hanmoto.Publication.Storage.TextMap
import Hanmoto.Publication.Store
import Hasql.Connection.Settings qualified as Settings
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import System.IO.Temp (withSystemTempDirectory)
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main = withHanmotoSuite $ \fixture ->
  defaultMain $
    testGroup
      "verified storage publication"
      [ testCase "bad upload never creates a manifest, then a crashed publish can resume" $
          withFreshResourceStoresSameDatabaseWithConnection fixture $ \connection ((_, StoreRunner first), (_, StoreRunner second)) ->
            withSystemTempDirectory "hanmoto-recovery" $ \root -> do
              let publisher = local connection root
                  expected = ExpectCurrent Nothing
                  interrupted = publisher {writer = crashAfterManifest publisher.writer}
                  losingResponse = publisher {writer = crashDuringStageCleanup publisher.writer}
                  page = "<head><title>Skip title</title></head><p> The  sun <span hidden>secret</span> rises. </p><style>hidden</style><script>skip</script>"
              publication <- KindID.genKindID @"pub"
              _ <- twice =<< first (createPublication publication)
              (file, manifest) <- bundle page
              bad <- twice =<< first (prepareRevision publisher publication actor (key "invalid") manifest)
              wrong <- body (Bytes.replicate (Bytes.length page) 97)
              _ <- twice =<< first (stageFile publisher publication actor (key "invalid") bad.uploadId file.sha256Digest wrong)
              failed <- requireRight =<< first (publishRevision publisher publication actor (key "invalid") bad.uploadId notes expected True)
              failed @?= Left (StorageFailure (DigestMismatch file.path))
              readerMissing publisher publication bad

              planned <- twice =<< first (prepareRevision publisher publication actor (key "resume") manifest)
              planned.missing @?= [file.sha256Digest]
              source <- body page
              _ <- twice =<< first (stageFile publisher publication actor (key "resume") planned.uploadId file.sha256Digest source)

              crashed <- try @IOException (first (publishRevision interrupted publication actor (key "resume") planned.uploadId notes expected True))
              assertBool "interrupted after the object write" (isLeft crashed)
              uncommitted <- requireRight =<< second (resolveRevision publication (ById planned.revisionId))
              uncommitted @?= Nothing
              _ <- requireRight =<< readManifest publisher.reader 10_000 publication planned.revisionId

              responseLoss <- try @IOException (second (publishRevision losingResponse publication actor (key "resume") planned.uploadId notes expected True))
              assertBool "interrupted after the commit" (isLeft responseLoss)
              result <- twice =<< second (publishRevision publisher publication actor (key "resume") planned.uploadId notes expected True)
              result.resultRevision @?= Just planned.revisionId
              result.resultSequence @?= Just 1
              observed <- requireJust =<< (requireRight =<< second (readCanonicalText publication planned.revisionId))
              observed.text @?= "The sun rises."
              locateQuote observed 4 "sun" "The " " rises." @?= QuoteFound 4
              locateQuote observed 0 "sun" "The " " rises." @?= QuoteMoved 4
              locateQuote observed 0 "secret" "" "" @?= QuoteMissing
              locateQuote (CanonicalText "aaaa" []) 0 "aa" "" "" @?= QuoteAmbiguous [0, 1, 2]
              locateQuote (CanonicalText "a sun, the sun." []) 2 "sun" "the " "." @?= QuoteContext 11
              locateQuote (CanonicalText "a sun, the sun." []) 2 "sun" "missing" "" @?= QuoteAmbiguous [2, 11]
              assertBool "canonical offsets have DOM mappings" (not (null observed.spans))

              duplicate <- twice =<< second (prepareRevision publisher publication actor (key "duplicate") manifest)
              duplicate.missing @?= []
              noChange <- twice =<< second (publishRevision publisher publication actor (key "duplicate") duplicate.uploadId notes (ExpectCurrent (Just planned.revisionId)) True)
              noChange.changed @?= False
              readerMissing publisher publication duplicate
              cutoff <- addUTCTime 60 <$> getCurrentTime
              _ <- twice =<< second (sweepStorage publisher cutoff)
              replayed <- twice =<< second (publishRevision publisher publication actor (key "duplicate") duplicate.uploadId notes (ExpectCurrent (Just planned.revisionId)) True)
              replayed @?= noChange,
        testCase "a shared blob survives one withdrawal and a failed manifest delete is retried" $
          withFreshResourceStoresSameDatabaseWithConnection fixture $ \connection ((_, StoreRunner first), (_, StoreRunner second)) ->
            withSystemTempDirectory "hanmoto-shared-blobs" $ \root -> do
              let publisher = local connection root
                  page = "<p>Shared bytes</p>"
                  publish publication prepared =
                    publishRevision publisher publication actor (key "publish") prepared.uploadId notes (ExpectCurrent Nothing) True
              left <- KindID.genKindID @"pub"
              right <- KindID.genKindID @"pub"
              _ <- twice =<< first (createPublication left)
              _ <- twice =<< second (createPublication right)
              (file, manifest) <- bundle page
              leftAttempt <- twice =<< first (prepareRevision publisher left actor (key "publish") manifest)
              rightAttempt <- twice =<< second (prepareRevision publisher right actor (key "publish") manifest)
              leftSource <- body page
              rightSource <- body page
              _ <- twice =<< first (stageFile publisher left actor (key "publish") leftAttempt.uploadId file.sha256Digest leftSource)
              _ <- twice =<< second (stageFile publisher right actor (key "publish") rightAttempt.uploadId file.sha256Digest rightSource)
              _ <- concurrently (first (publish left leftAttempt) >>= twice) (second (publish right rightAttempt) >>= twice)
              Just newest <- twice =<< first (claimThumbnail publisher "first-owner")
              Just previous <- twice =<< second (claimThumbnail publisher "second-owner")
              let byPublication target = if newest.publication == target then newest else previous
                  leftClaim = byPublication left
                  rightClaim = byPublication right
                  leftObject = thumbnailKey left leftAttempt.revisionId
                  rightObject = thumbnailKey right rightAttempt.revisionId
                  picture = Bytes.pack [82, 73, 70, 70, 44, 0, 0, 0, 87, 69, 66, 80, 86, 80, 56, 76, 31, 0, 0, 0, 47, 127, 194, 99, 0, 7, 208, 255, 136, 254, 7, 0, 20, 233, 255, 127, 138, 232, 127, 234, 127, 255, 251, 223, 255, 254, 247, 191, 255, 11, 2, 0]
              leftClaim.revision @?= leftAttempt.revisionId
              rightClaim.revision @?= rightAttempt.revisionId
              -- Simulate a crash between the storage write and the SQL commit.
              abandoned <- body picture
              old <- requireRight =<< publisher.writer.createObject leftObject (fromIntegral (Bytes.length picture)) abandoned
              (twice =<< first (storeThumbnail publisher leftClaim picture)) >>= (@?= True)
              (twice =<< second (storeThumbnail publisher rightClaim picture)) >>= (@?= True)
              ready <- (requireRight =<< first (readThumbnail left leftAttempt.revisionId)) >>= requireJust
              assertBool "stale generation was replaced" (ready.generation /= old.generation)
              objectInfo <- requireRight =<< publisher.reader.inspectObject leftObject
              objectInfo.generation @?= ready.generation
              (twice =<< first (storeThumbnail publisher leftClaim picture)) >>= (@?= False)
              let manifestFailure = failManifestDeletes publisher.writer
                  blocked =
                    publisher
                      { writer =
                          manifestFailure
                            { deleteObject = \object generation ->
                                if object == leftObject then pure (Left (UnavailableObject object)) else manifestFailure.deleteObject object generation
                            }
                      }
              retired <- requireRight =<< first (withdrawRevision blocked left actor (key "withdraw") leftAttempt.revisionId "withdraw" Nothing)
              case retired of
                Left (CleanupPending _ (StorageFailure (UnavailableObject _))) -> pure ()
                other -> assertFailure ("Expected durable pending cleanup, got " <> show other)
              absent <- requireRight =<< first (resolveRevision left Current)
              absent @?= Nothing
              _ <- requireRight =<< readManifest publisher.reader 10_000 left leftAttempt.revisionId
              (requireRight =<< first (readThumbnail left leftAttempt.revisionId)) >>= (@?= Nothing)
              (twice =<< first (storeThumbnail publisher leftClaim picture)) >>= (@?= False)
              _ <- requireRight =<< publisher.reader.inspectObject leftObject
              cutoff <- addUTCTime (-60) <$> getCurrentTime
              _ <- twice =<< second (sweepStorage publisher cutoff)
              publisher.reader.inspectObject leftObject >>= (@?= Left (MissingObject leftObject))
              (twice =<< second (cleanThumbnails publisher Nothing)) >>= (@?= 0)
              readerMissing publisher left leftAttempt
              _ <- requireRight =<< publisher.reader.inspectObject (blobKey file.sha256Digest)
              _ <- twice =<< second (erasePublication publisher right actor (key "erase"))
              (requireRight =<< second (readThumbnail right rightAttempt.revisionId)) >>= (@?= Nothing)
              publisher.reader.inspectObject rightObject >>= (@?= Left (MissingObject rightObject))
              _ <- twice =<< second (sweepStorage publisher cutoff)
              readerMissing publisher right rightAttempt
              let blob = blobKey file.sha256Digest
              publisher.reader.inspectObject blob >>= (@?= Left (MissingObject blob))
      ]

local :: Text -> FilePath -> Publisher
local connection root =
  Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 10_000

createPublication :: (PublicationEffects es) => PublicationId -> Eff es (Either PublicationFailure PublicationResult)
createPublication publication =
  submitPublication publication actor (key "create") (CreatePublication "owner" (PublicationMetadata "Fixture" Nothing))

readerMissing :: Publisher -> PublicationId -> PreparedRevision -> IO ()
readerMissing publisher publication prepared =
  readManifest publisher.reader 10_000 publication prepared.revisionId
    >>= (@?= Left (MissingObject (manifestKey publication prepared.revisionId)))

crashAfterManifest :: ObjectWriter -> ObjectWriter
crashAfterManifest writer =
  writer
    { createObject = \object maximumBytes source -> do
        outcome <- writer.createObject object maximumBytes source
        if "manifests/" `Text.isPrefixOf` objectKeyText object
          then throwIO (userError "fixture interrupt after manifest write")
          else pure outcome
    }

crashDuringStageCleanup :: ObjectWriter -> ObjectWriter
crashDuringStageCleanup writer =
  writer
    { deleteObject = \object generation ->
        if "staging/" `Text.isPrefixOf` objectKeyText object
          then throwIO (userError "fixture interrupt after commit")
          else writer.deleteObject object generation
    }

failManifestDeletes :: ObjectWriter -> ObjectWriter
failManifestDeletes writer =
  writer
    { deleteObject = \object generation ->
        if "manifests/" `Text.isPrefixOf` objectKeyText object
          then pure (Left (UnavailableObject object))
          else writer.deleteObject object generation
    }

bundle :: ByteString -> IO (ManifestFile, Manifest)
bundle contents = do
  path <- requireJust (relativePath "index.html")
  media <- requireJust (mediaType "text/html")
  size <- requireJust (byteSize (toInteger (Bytes.length contents)))
  let file = ManifestFile path (hashBytes (Lazy.fromStrict contents)) size media
  manifest <- requireRight (makeManifest defaultManifestLimits Nothing [file])
  pure (file, manifest)

body :: ByteString -> IO BodyReader
body contents = do
  state <- newIORef contents
  pure (atomicModifyIORef' state (\remaining -> (Bytes.empty, remaining)))

actor :: CommandActor
actor = CommandActor "editor" Nothing

notes :: RevisionMetadata
notes = RevisionMetadata Nothing Nothing

key :: Text -> OperationKey
key value = maybe (error "Invalid test operation key") id (operationKey value)

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure

requireJust :: Maybe a -> IO a
requireJust = maybe (assertFailure "Expected a fixture value") pure

twice :: (Show a, Show b) => Either a (Either b c) -> IO c
twice = requireRight >=> requireRight
