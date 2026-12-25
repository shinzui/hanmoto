-- | The hanmoto.v1 facts over HTTP and the outbox gate, with no broker.
--
-- Facts land in the commit-ordered fact log. With no Kafka worker running,
-- nothing writes keiro.keiro_outbox.
module Main (main) where

import AssociationFixture
import Control.Monad (forM_)
import Data.Aeson (Value (..), encode)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.ByteString.Lazy.Char8 qualified as LazyChar
import Data.IORef (newIORef)
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (nub)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (addUTCTime, getCurrentTime)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication
import Hanmoto.Client (publicationClient, serviceClient)
import Hanmoto.Events.Api
import Hanmoto.Integration.Events qualified as Integration
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Grant qualified as Grant
import Hanmoto.Publication.Manifest (defaultManifestLimits, digestText, hashBytes)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Management (Management (..), ShareConfig (..), ViewGrantConfig (..), storedAssociation)
import Hanmoto.Server.Mori (unavailableMori)
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Kiroku.Store.Transaction (runTransaction)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Network.Wai.Handler.Warp (testWithApplication)
import Relay.Pagination (Connection (..), Edge (..), PageInfo (..))
import Relay.Pagination.Servant (forwardPage)
import Servant.Client (BaseUrl (..), ClientM, Scheme (..), mkClientEnv, runClientM)
import Servant.Health (ProbeVerdict (..))
import Servant.Types.SourceT (source)
import System.IO.Temp (withSystemTempDirectory)
import Test.Tasty (defaultMain)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main = withHanmotoSuite $ \database ->
  defaultMain $
    testCase "an event reader pages facts in commit order and nothing writes the outbox without a worker" $
      withFreshResourceStoresSameDatabaseWithConnection database $ \connection ((_, StoreRunner runStore), _) ->
        withSystemTempDirectory "hanmoto-events-feed" $ \root -> do
          roles <- newIORef Map.empty
          publishers <- newIORef Map.empty
          signer <- either (assertFailure . show) pure (Grant.newSigner "fixture" (Bytes.replicate 32 1))
          domain <- maybe (assertFailure "bad fixture domain") pure (Grant.contentDomain "content.fixture")
          let publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 100_000
              grants = ViewGrantConfig (pure signer) domain 600 getCurrentTime
              shares = ShareConfig "https://guest.fixture" "guest.fixture" 600 3_600
              settings = Management (fixtureAuthority roles publishers) publisher runStore "https://shell.fixture" Nothing (Just grants) (Just shares) (storedAssociation runStore) [] unavailableMori Nothing
              count :: Text -> IO Int64
              count table = runStore (runTransaction (Tx.statement () (preparable ("SELECT count(*) FROM " <> table) Enc.noParams (Dec.singleRow (Dec.column (Dec.nonNullable Dec.int8)))))) >>= either (assertFailure . show) pure
          testWithApplication (mkAppWithManagement settings (pure Healthy) (pure Healthy)) $ \port -> do
            manager <- newManager defaultManagerSettings
            let environment = mkClientEnv manager (BaseUrl Http "127.0.0.1" port "")
                database' :: forall a. Tx.Transaction a -> IO a
                database' tx = runStore (runTransaction tx) >>= either (assertFailure . show) pure
            exercise (\request -> runClientM request environment >>= either (assertFailure . show) pure) count database'

exercise :: (forall a. ClientM a -> IO a) -> (Text -> IO Int64) -> (forall a. Tx.Transaction a -> IO a) -> IO ()
exercise call count transact = do
  let api = publicationClient . KindID.toText
      create title = do
        identity <- KindID.genKindID @"pub"
        _ <- call ((api identity).create ownerToken Nothing (Just ("create:" <> title)) (PublicationDraft title Nothing Nothing)) >>= success
        pure identity
      publish identity key contents = do
        let digest = digestText (hashBytes (Lazy.fromStrict contents))
            draft = ManifestDraft Nothing [ManifestEntry "index.html" digest (fromIntegral (Bytes.length contents)) "text/html"]
        prepared <- call ((api identity).prepare ownerToken Nothing (Just key) draft) >>= success
        forM_ prepared.missing $ \missing ->
          call ((api identity).upload prepared.uploadId missing ownerToken Nothing (Just key) (source [UploadBytes contents])) >>= success
        let request = PublishRequest prepared.uploadId Nothing Nothing True Nothing
        result <- call ((api identity).publish ownerToken Nothing (Just key) request) >>= success
        pure (result, call ((api identity).publish ownerToken Nothing (Just key) request) >>= success)
      feed token cursor size types = call (serviceClient.events.list token Nothing (forwardPage size cursor) types)
      walk cursor collected types = do
        page <- feed readerToken cursor 2 types >>= pageSuccess
        let next = collected <> map (.node) page.edges
        if page.pageInfo.hasNextPage
          then walk page.pageInfo.endCursor next types
          else pure (next, page.pageInfo.endCursor)

  report <- create "Confidential report title"
  (first, replay) <- publish report "report-1" "<p>Confidential paragraph</p>"
  (second, _) <- publish report "report-2" "<p>Second</p>"
  _ <- replay
  _ <- call ((api report).setLabel "reviewed-by-legal" ownerToken Nothing (Just "label") (LabelRevision second.revision)) >>= success
  _ <- call ((api report).withdraw first.revision ownerToken Nothing (Just "withdraw") (WithdrawRequest "Confidential reason" Nothing)) >>= success
  share <- call ((api report).createShare ownerToken Nothing (Just "share") (ShareDraft Internal Nothing True (Just "Confidential note") Nothing)) >>= success
  _ <- call ((api report).revokeShare share.share ownerToken Nothing) >>= success
  draft <- create "Draft"
  _ <- publish draft "draft-1" "<p>Draft</p>"
  _ <- call ((api draft).erase ownerToken Nothing (Just "erase")) >>= success

  -- The gate: without a Kafka worker, no outbox row exists.
  count "keiro.keiro_outbox" >>= (@?= 0)

  -- Only the event reader reads the feed.
  forM_ [ownerToken, indexerToken] $ \token ->
    feed token Nothing 10 [] >>= \case
      PageForbidden _ -> pure ()
      _ -> assertFailure "Expected the event feed to be denied"
  feed readerToken Nothing 10 ["NoSuchEvent"] >>= \case
    PageInvalid _ -> pure ()
    _ -> assertFailure "Expected an unknown event type to be rejected"

  (entries, cursor) <- walk Nothing [] []
  map (\entry -> (entry.publication, entry.eventType)) entries
    @?= [ (KindID.toText report, "PublicationCreated"),
          (KindID.toText report, "RevisionPublished"),
          (KindID.toText report, "RevisionPublished"),
          (KindID.toText report, "RevisionLabelled"),
          (KindID.toText report, "RevisionWithdrawn"),
          (KindID.toText report, "ShareLinkCreated"),
          (KindID.toText report, "ShareLinkRevoked"),
          -- Erasure leaves only the draft's erasure fact.
          (KindID.toText draft, "PublicationErased")
        ]
  -- The replayed publish added nothing; message identities are unique.
  length (nub (map (.messageId) entries)) @?= length entries
  forM_ entries $ \entry -> entry.source @?= "hanmoto"
  forM_ entries $ \entry -> field "actor" entry.payload @?= Just (String "owner")
  (replayed, _) <- walk Nothing [] []
  replayed @?= entries

  -- The cursor resumes after the last fact seen; the type filter narrows.
  later <- create "Later"
  resumed <- feed readerToken cursor 10 [] >>= pageSuccess
  map (\edge -> (edge.node.publication, edge.node.eventType)) resumed.edges @?= [(KindID.toText later, "PublicationCreated")]
  (revisions, _) <- walk Nothing [] ["RevisionPublished", "RevisionWithdrawn"]
  map (.eventType) revisions @?= ["RevisionPublished", "RevisionPublished", "RevisionWithdrawn"]

  -- No title, content, note, label name or withdrawal reason leaves Hanmoto.
  forM_ entries $ \entry -> do
    let wire = Text.pack (LazyChar.unpack (encode entry))
    forM_ ["Confidential", "reviewed-by-legal"] $ \secret ->
      assertBool ("an event leaked " <> Text.unpack secret) (not (secret `Text.isInfixOf` wire))
  count "hanmoto.public_facts" >>= (@?= fromIntegral (length entries + 1))
  -- Retention never removes a fact a relay has not copied.
  future <- addUTCTime 3_600 <$> getCurrentTime
  transact $
    Tx.statement () $
      preparable
        "INSERT INTO hanmoto.public_fact_relays (relay, position) SELECT 'kafka', position FROM hanmoto.public_facts ORDER BY position OFFSET 2 LIMIT 1"
        Enc.noParams
        Dec.noResult
  transact (Integration.pruneFactsTx future) >>= (@?= 3)
  (kept, _) <- walk Nothing [] []
  kept @?= drop 3 entries <> map (.node) resumed.edges
  transact (Tx.statement () (preparable "DELETE FROM hanmoto.public_fact_relays" Enc.noParams Dec.noResult))
  transact (Integration.pruneFactsTx future) >>= (@?= fromIntegral (length kept))
  assertBool "a publication fact carries its manifest digest" $
    any (\entry -> entry.eventType == "RevisionPublished" && field "manifestDigest" entry.payload == Just (String ("sha256:" <> first.digest))) entries
  where
    field name (FactPayload value) = case value of
      Object fields -> KeyMap.lookup name fields
      _ -> Nothing
