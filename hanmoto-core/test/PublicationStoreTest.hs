module Main (main) where

import Control.Concurrent.Async (concurrently)
import Control.Monad ((>=>))
import Data.ByteString.Lazy qualified as Bytes
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text.Encoding qualified as Text
import Effectful (Eff, IOE, runEff)
import Effectful.Error.Static (Error, runErrorNoCallStack)
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Migrations.TestSupport qualified as TestDatabase
import Hanmoto.Publication.Identity
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Revision
import Hanmoto.Publication.Store
import Hasql.Transaction qualified as Tx
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabase)
import Kiroku.Store qualified as Kiroku
import Kiroku.Store.Effect (Store, runStoreResource)
import Kiroku.Store.Effect.Resource (KirokuStoreResource, withKirokuStore)
import Kiroku.Store.Error (StoreError)
import Kiroku.Store.Read (getStream)
import Kiroku.Store.Transaction (runTransaction)
import Kiroku.Store.Types (StreamInfo (version), StreamName (..))
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main = withHanmotoSuite $ \fixture ->
  defaultMain $
    testGroup
      "publication store"
      [ testCase "replay, rollback, withdrawal, addressing and erasure" $
          withFreshResourceStoresSameDatabase fixture $ \((_, StoreRunner write), (_, StoreRunner observe)) -> do
            publication <- KindID.genKindID @"pub"
            firstId <- newRevisionId
            secondId <- newRevisionId
            duplicateId <- newRevisionId
            first <- verified firstId "first"
            second <- verified secondId "second"
            duplicate <- verified duplicateId "first"
            let submit key = submitPublication publication author (testKey key)
                commit key = write . submit key >=> twice
                observed = observe . readPublication >=> requireRight
                details = PublicationMetadata "Hanmoto fixture" (Just "A description to erase")
                notes = RevisionMetadata (Just "A private message to erase") Nothing
                stream = StreamName ("publication-" <> KindID.toText publication)

            _ <- commit "create" (CreatePublication "owner" details)
            firstResult <- commit "first" (PublishRevision first notes (ExpectCurrent Nothing) True)
            firstResult.resultSequence @?= Just 1
            versionBefore <- requireRight =<< write (getStream stream)
            noChange <- commit "same" (PublishRevision duplicate notes (ExpectCurrent (Just firstId)) True)
            noChange.changed @?= False
            noChange.resultRevision @?= Just firstId
            versionAfter <- requireRight =<< write (getStream stream)
            fmap (.version) versionAfter @?= fmap (.version) versionBefore

            secondResult <- commit "second" (PublishRevision second notes (ExpectCurrent (Just firstId)) True)
            secondResult.resultSequence @?= Just 2
            retry <- twice =<< observe (submit "first" (PublishRevision first notes (ExpectCurrent Nothing) True))
            retry @?= firstResult
            stale <- requireRight =<< observe (submit "stale" (SetCurrentRevision firstId (ExpectCurrent (Just firstId))))
            stale @?= Left (CurrentConflict (Just secondId))
            badRetry <- requireRight =<< observe (submit "first" (SetCurrentRevision firstId AnyCurrent))
            badRetry @?= Left OperationKeyConflict

            _ <- commit "rollback" (SetCurrentRevision firstId (ExpectCurrent (Just secondId)))
            _ <- commit "label" (SetRevisionLabel "demo" firstId)
            firstSequence <- requireJust (revisionSequence 1)
            addressed <- traverse (observe . resolveRevision publication >=> requireRight) [Current, ById firstId, BySequence firstSequence, ByLabel "demo"]
            map (fmap (.revisionId)) addressed @?= replicate 4 (Just firstId)
            _ <- commit "withdraw" (WithdrawRevision firstId "withdrawal reason" (Just secondId))
            nextCurrent <- requireRight =<< observe (resolveRevision publication Current)
            fmap (.revisionId) nextCurrent @?= Just secondId
            withdrawn <- requireJust =<< (requireRight =<< observe (resolveRevision publication (ById firstId)))
            assertBool "withdrawn revision has an audit timestamp" (withdrawn.withdrawnAt /= Nothing)
            _ <- commit "archive" ArchivePublication
            archived <- requireJust =<< observed publication
            (fst archived).status @?= Archived
            _ <- commit "restore" RestorePublication
            live <- requireJust =<< observed publication
            _ <- requireRight =<< write (runTransaction (Tx.sql "DELETE FROM hanmoto.blob_references; DELETE FROM hanmoto.publication_state"))
            rebuilt <- twice =<< observe (rebuildPublicationProjection publication)
            rebuilt @?= fst live

            _ <- commit "erase" ErasePublication
            tombstone <- twice =<< observe (rebuildPublicationProjection publication)
            tombstone.status @?= Erased
            tombstone.owner @?= Nothing
            tombstone.revisions @?= mempty
            tombstone.labels @?= mempty
            tombstone.lastActor @?= author.principal
            final <- observed publication
            final @?= Just (tombstone, Nothing)
            notesAfterErase <- requireRight =<< observe (readRevisionMetadata publication firstId)
            notesAfterErase @?= Nothing,
        testCase "a new store can replay a committed receipt after the original pool closes" $
          TestDatabase.withFreshDatabase fixture $ \connection -> do
            publication <- KindID.genKindID @"pub"
            revisionId <- newRevisionId
            revision <- verified revisionId "pinned only"
            let submit key = submitPublication publication author (testKey key)
                publish = submit "publish" (PublishRevision revision (RevisionMetadata Nothing Nothing) (ExpectCurrent Nothing) False)
            _ <- twice =<< runAgainst connection (submit "create" (CreatePublication "owner" (PublicationMetadata "Restart fixture" Nothing)))
            result <- twice =<< runAgainst connection publish
            result.resultCurrent @?= Nothing
            retried <- twice =<< runAgainst connection publish
            retried @?= result
            addressed <- requireRight =<< runAgainst connection (resolveRevision publication (ById revisionId))
            fmap (.revisionId) addressed @?= Just revisionId,
        testCase "concurrent publishers using one expected current yield one winner" $
          withFreshResourceStoresSameDatabase fixture $ \((_, StoreRunner leftStore), (_, StoreRunner rightStore)) -> do
            publication <- KindID.genKindID @"pub"
            baseId <- newRevisionId
            leftId <- newRevisionId
            rightId <- newRevisionId
            base <- verified baseId "base"
            left <- verified leftId "left"
            right <- verified rightId "right"
            let submit key = submitPublication publication author (testKey key)
                notes = RevisionMetadata Nothing Nothing
                publish revision = PublishRevision revision notes (ExpectCurrent (Just baseId)) True
            _ <- twice =<< leftStore (submit "new" (CreatePublication "owner" (PublicationMetadata "Race fixture" Nothing)))
            _ <- twice =<< leftStore (submit "base" (PublishRevision base notes (ExpectCurrent Nothing) True))
            (leftResult, rightResult) <- concurrently (leftStore (submit "left" (publish left))) (rightStore (submit "right" (publish right)))
            outcomes <- traverse requireRight [leftResult, rightResult]
            case outcomes of
              [Right winner, Left (CurrentConflict losingCurrent)] -> winner.resultCurrent @?= losingCurrent
              [Left (CurrentConflict losingCurrent), Right winner] -> winner.resultCurrent @?= losingCurrent
              other -> assertFailure ("Expected one winner and one current conflict. Observed " <> show other)
      ]

author :: CommandActor
author = CommandActor "editor" (Just "session")

verified :: RevisionId -> Text -> IO VerifiedRevision
verified revision contents = do
  path <- requireJust (relativePath "index.html")
  media <- requireJust (mediaType "text/html")
  let bytes = Bytes.fromStrict (Text.encodeUtf8 contents)
  size <- requireJust (byteSize (toInteger (Bytes.length bytes)))
  VerifiedRevision revision <$> requireRight (makeManifest defaultManifestLimits Nothing [ManifestFile path (hashBytes bytes) size media])

testKey :: Text -> OperationKey
testKey = maybe (error "Invalid fixture operation key") id . operationKey

requireJust :: Maybe a -> IO a
requireJust = maybe (assertFailure "Expected a value") pure

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure

twice :: (Show a, Show b) => Either a (Either b c) -> IO c
twice = requireRight >=> requireRight

runAgainst :: Text -> Eff '[Store, Error StoreError, KirokuStoreResource, IOE] a -> IO (Either StoreError a)
runAgainst connection action =
  runEff (withKirokuStore (Kiroku.defaultConnectionSettings connection) (runErrorNoCallStack (runStoreResource action)))
