module Main (main) where

import Control.Monad (replicateM_)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.Functor.Contravariant (contramap)
import Data.IORef (atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.Int (Int32, Int64)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Identity (newRevisionId, revisionIdText)
import Hanmoto.Publication.Manifest (defaultManifestLimits, digestText, hashBytes)
import Hanmoto.Publication.Storage (Generation (..), ObjectInfo (..), ObjectReader (..), ObjectWriter (..), legacyThumbnailKey, thumbnailKey)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish
import Hanmoto.Publication.Thumbnail
import Hanmoto.Server.Thumbnails
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Kiroku.Store.Transaction (runTransaction)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types
import Network.Wai (requestHeaders, responseLBS)
import Network.Wai.Handler.Warp (testWithApplication)
import System.IO.Temp (withSystemTempDirectory)
import Test.Tasty (defaultMain)
import Test.Tasty.HUnit (assertFailure, testCase, (@?=))

main :: IO ()
main = withHanmotoSuite $ \fixture ->
  defaultMain $
    testCase "claims, retries and stores only the active worker's bounded capture" $
      withFreshResourceStoresSameDatabaseWithConnection fixture $ \connection ((_, StoreRunner run), _) ->
        withSystemTempDirectory "hanmoto-thumbnail-worker" $ \root -> do
          publication <- KindID.genKindID @"pub"
          revision <- newRevisionId
          let publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 1_000_000
              execute sql = run (runTransaction (Tx.statement () (preparable sql Enc.noParams Dec.noResult))) >>= right
              due = execute "UPDATE hanmoto.revision_thumbnails SET next_attempt_at = clock_timestamp()"
              reset = do
                execute "TRUNCATE hanmoto.revision_thumbnails"
                right =<< run (runTransaction (Tx.statement (KindID.toText publication, revisionIdText revision) insertPending))
              state = run (runTransaction currentState) >>= right
              image = Bytes.pack [82, 73, 70, 70, 26, 0, 0, 0, 87, 69, 66, 80, 86, 80, 56, 76, 14, 0, 0, 0, 47, 127, 199, 43, 1, 7, 16, 17, 253, 15, 68, 68, 255, 3]
              legacy = Bytes.pack [82, 73, 70, 70, 44, 0, 0, 0, 87, 69, 66, 80, 86, 80, 56, 76, 31, 0, 0, 0, 47, 127, 194, 99, 0, 7, 208, 255, 136, 254, 7, 0, 20, 233, 255, 127, 138, 232, 127, 234, 127, 255, 251, 223, 255, 254, 247, 191, 255, 11, 2, 0]
          token <- maybe (assertFailure "Invalid fixture token") pure (rendererToken "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
          manager <- Http.newManager Http.defaultManagerSettings
          fallback <- Http.parseRequest "http://127.0.0.1:1"
          reset
          _ <- renderPending (ThumbnailWorker publisher run manager fallback token)
          state >>= (@?= ("pending", 0, Nothing, Nothing))
          reply <- newIORef (status422, "application/json", "{\"detail\":\"navigation\"}")
          testWithApplication
            ( pure $ \request respond -> do
                lookup hAuthorization (requestHeaders request) @?= Just (rendererAuthorization token)
                (status, media, bytes) <- readIORef reply
                respond (responseLBS status [(hContentType, media)] bytes)
            )
            $ \port -> do
              endpoint <- Http.parseRequest ("http://127.0.0.1:" <> show port)
              let step = renderPending (ThumbnailWorker publisher run manager endpoint token) >>= (@?= 1)
              replicateM_ 5 (due >> step)
              state >>= (@?= ("failed", 5, Nothing, Just "navigation"))

              reset
              writeIORef reply (status404, "application/json", "{}")
              step
              state >>= (@?= ("failed", 1, Nothing, Just "revision_unavailable"))

              reset
              writeIORef reply (status200, "image/webp", Lazy.replicate 262145 0)
              step
              state >>= (@?= ("pending", 1, Nothing, Just "too_large"))
              due
              -- Change the width in the VP8L header while preserving the container.
              writeIORef reply (status200, "image/webp", Lazy.fromStrict (Bytes.take 21 image <> "\0" <> Bytes.drop 22 image))
              step
              state >>= (@?= ("pending", 2, Nothing, Just "dimensions"))

              reset
              Just old <- right =<< (right =<< run (claimThumbnail publisher "old"))
              due
              Just new <- right =<< (right =<< run (claimThumbnail publisher "new"))
              right =<< run (failThumbnail old "entry")
              right =<< run (returnThumbnail old)
              (right =<< (right =<< run (storeThumbnail publisher old image))) >>= (@?= False)
              state >>= (@?= ("pending", 2, Just "new", Nothing))
              (right =<< (right =<< run (storeThumbnail publisher new image))) >>= (@?= True)
              _ <- right =<< publisher.reader.inspectObject (thumbnailKey new.publication new.revision)
              saved <- right =<< run (readThumbnail new.publication new.revision)
              fmap (.digest) saved @?= Just (digestText (hashBytes (Lazy.fromStrict image)))
              fmap (.highResolution) saved @?= Just True

              reset
              writeIORef reply (status200, "image/webp", Lazy.fromStrict image)
              step
              state >>= (@?= ("ready", 1, Nothing, Nothing))

              reset
              let legacyKey = legacyThumbnailKey publication revision
                  legacySize = fromIntegral (Bytes.length legacy)
                  legacyDigest = digestText (hashBytes (Lazy.fromStrict legacy))
              source <- newIORef legacy
              legacyInfo <- right =<< publisher.writer.createObject legacyKey legacySize (atomicModifyIORef' source ("",))
              let Generation generation = legacyInfo.generation
              right =<< run (runTransaction (Tx.statement (generation, legacyDigest, fromIntegral legacySize) setLegacyReady))
              let savedThumbnail = right =<< run (readThumbnail publication revision)
              fmap (.digest) <$> savedThumbnail >>= (@?= Just legacyDigest)

              writeIORef reply (status200, "image/webp", Lazy.fromStrict legacy)
              step
              state >>= (@?= ("ready", 0, Nothing, Nothing))

              due
              writeIORef reply (status422, "application/json", "{\"detail\":\"navigation\"}")
              step
              fmap (.digest) <$> savedThumbnail >>= (@?= Just legacyDigest)

              due
              writeIORef reply (status200, "image/webp", Lazy.fromStrict image)
              step
              fmap (.highResolution) <$> savedThumbnail >>= (@?= Just True)

setLegacyReady :: Statement (Text, Text, Int64) ()
setLegacyReady =
  preparable
    "UPDATE hanmoto.revision_thumbnails SET state = 'ready', generation = $1, digest = $2, bytes = $3, rendered_at = clock_timestamp()"
    ( contramap (\(generation, _, _) -> generation) textParam
        <> contramap (\(_, digest, _) -> digest) textParam
        <> contramap (\(_, _, bytes) -> bytes) (Enc.param (Enc.nonNullable Enc.int8))
    )
    Dec.noResult
  where
    textParam = Enc.param (Enc.nonNullable Enc.text)

insertPending :: Statement (Text, Text) ()
insertPending =
  preparable
    "INSERT INTO hanmoto.revision_thumbnails (publication_id, revision_id, requested_at) VALUES ($1, $2, clock_timestamp())"
    (contramap fst textParam <> contramap snd textParam)
    Dec.noResult
  where
    textParam = Enc.param (Enc.nonNullable Enc.text)

currentState :: Tx.Transaction (Text, Int32, Maybe Text, Maybe Text)
currentState =
  Tx.statement () $
    preparable "SELECT state, attempts, claim_id, failure FROM hanmoto.revision_thumbnails" Enc.noParams $
      Dec.singleRow $
        (,,,)
          <$> Dec.column (Dec.nonNullable Dec.text)
          <*> Dec.column (Dec.nonNullable Dec.int4)
          <*> Dec.column (Dec.nullable Dec.text)
          <*> Dec.column (Dec.nullable Dec.text)

right :: (Show e) => Either e a -> IO a
right = either (assertFailure . show) pure
