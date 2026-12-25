-- | Plan 6 M3 producer acceptance: the hanmoto.v1 facts reach a real
-- Kafka-compatible broker at least once, in per-publication order, attributable
-- and redacted.
--
-- Set HANMOTO_TEST_KAFKA_BROKERS (for example 127.0.0.1:9092) to run the broker
-- case. Each run publishes under a unique topic prefix. The share-fact producer
-- fixture is tests/fixtures/hanmoto-v1/share-link-facts.json; set
-- HANMOTO_ACCEPT_FIXTURES=1 to rewrite it after an intended contract change.
module Main (main) where

import AssociationFixture
import Control.Monad (forM_, unless, when)
import Data.Aeson (Value (..), decodeStrict, eitherDecodeFileStrict, eitherDecodeStrict, object, (.=))
import Data.Aeson.Encode.Pretty (Config (..), Indent (..), defConfig, encodePretty')
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (newIORef)
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (nubBy)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, mapMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Time (getCurrentTime)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Publication
import Hanmoto.Client (publicationClient, serviceClient)
import Hanmoto.Events.Api (EventEntry (..), EventRoutes (..), FactPayload (..))
import Hanmoto.Integration.Events (ShareFactKind (..), shareMessageIdentity)
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Grant qualified as Grant
import Hanmoto.Publication.Manifest (defaultManifestLimits, digestText, hashBytes)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Management (Management (..), ShareConfig (..), ViewGrantConfig (..), storedAssociation)
import Hanmoto.Server.Mori (MoriProjects (..), ProjectResolution (..))
import Hanmoto.Workers.Outbox (KafkaSettings (..), OutboxSettings (..), publishOnce, relayFacts, withKafkaPublisher)
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Kafka.Consumer
  ( BrokerAddress (..),
    ConsumerGroupId (..),
    ConsumerRecord (..),
    KafkaLogLevel (KafkaLogEmerg),
    OffsetReset (Earliest),
    Timeout (..),
    TopicName (..),
    brokersList,
    closeConsumer,
    groupId,
    logLevel,
    newConsumer,
    noAutoCommit,
    offsetReset,
    pollMessage,
    topics,
  )
import Kafka.Types (headersToList)
import Keiro.Outbox (OutboxPublishSummary (..), PublishOutcome (PublishFailed))
import Keiro.Test.Postgres (Fixture, StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Kiroku.Store.Connection qualified as Kiroku
import Kiroku.Store.Transaction (runTransaction)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Network.Wai.Handler.Warp (testWithApplication)
import Relay.Pagination (Connection (..), Edge (..))
import Relay.Pagination.Servant (forwardPage)
import Servant.Client (BaseUrl (..), ClientM, Scheme (..), mkClientEnv, runClientM)
import Servant.Health (ProbeVerdict (..))
import Servant.Types.SourceT (source)
import System.Environment (lookupEnv)
import System.IO.Temp (withSystemTempDirectory)
import System.Timeout (timeout)
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

fixturePath :: FilePath
fixturePath = "../tests/fixtures/hanmoto-v1/share-link-facts.json"

main :: IO ()
main = do
  brokers <- lookupEnv "HANMOTO_TEST_KAFKA_BROKERS"
  withHanmotoSuite $ \database ->
    defaultMain $
      testGroup "publication events" $
        [testCase "share facts have stable, distinct identities" identities]
          <> [ testCase "the worker delivers attributable, redacted facts at least once and in order" (delivered database (Text.pack listed))
             | Just listed <- [brokers]
             ]

identities :: IO ()
identities = do
  let created = shareMessageIdentity ShareCreatedFact "share_one"
  shareMessageIdentity ShareCreatedFact "share_one" @?= created
  assertBool "created and revoked differ" (snd created /= snd (shareMessageIdentity ShareRevokedFact "share_one"))
  assertBool "shares differ" (snd created /= snd (shareMessageIdentity ShareCreatedFact "share_two"))

data Delivery = Delivery
  { messageId :: !Text,
    eventType :: !Text,
    key :: !(Maybe ByteString),
    payload :: !ByteString,
    headers :: ![(ByteString, ByteString)]
  }

delivered :: Fixture -> Text -> IO ()
delivered database brokers =
  withFreshResourceStoresSameDatabaseWithConnection database $ \connection ((_, StoreRunner runStore), _) ->
    withSystemTempDirectory "hanmoto-publication-events" $ \root -> do
      roles <- newIORef Map.empty
      publishers <- newIORef (Map.fromList [("mori://fixture/kikan", Set.fromList [owner])])
      signer <- either (assertFailure . show) pure (Grant.newSigner "fixture" (Bytes.replicate 32 1))
      domain <- maybe (assertFailure "bad fixture domain") pure (Grant.contentDomain "content.fixture")
      suffix <- KindID.toText <$> KindID.genKindID @"run"
      let publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 100_000
          mori = MoriProjects (\reference -> pure (if reference == "mori://fixture/kikan" then ProjectCanonical reference else ProjectUnknown))
          grants = ViewGrantConfig (pure signer) domain 600 getCurrentTime
          shares = ShareConfig "https://guest.fixture" "guest.fixture" 600 3_600
          settings = Management (fixtureAuthority roles publishers) publisher runStore "https://shell.fixture" Nothing (Just grants) (Just shares) (storedAssociation runStore) [] mori Nothing
          kafka = KafkaSettings (Text.splitOn "," brokers) ("hanmoto-test-" <> Text.replace "_" "-" suffix <> ".")
          topic = kafka.topicPrefix <> "hanmoto.publications.v1"
          outbox = OutboxSettings 32 10 0 300 1 60 86_400 7
          count :: Text -> IO Int64
          count table = runStore (runTransaction (Tx.statement () (preparable ("SELECT count(*) FROM " <> table) Enc.noParams (Dec.singleRow (Dec.column (Dec.nonNullable Dec.int8)))))) >>= either (assertFailure . show) pure
      testWithApplication (mkAppWithManagement settings (pure Healthy) (pure Healthy)) $ \port -> do
        manager <- newManager defaultManagerSettings
        let environment = mkClientEnv manager (BaseUrl Http "127.0.0.1" port "")
            call :: ClientM a -> IO a
            call request = runClientM request environment >>= either (assertFailure . show) pure
            api = publicationClient . KindID.toText
            publish identity key contents association = do
              let digest = digestText (hashBytes (Lazy.fromStrict contents))
                  draft = ManifestDraft Nothing [ManifestEntry "index.html" digest (fromIntegral (Bytes.length contents)) "text/html"]
              prepared <- call ((api identity).prepare ownerToken Nothing (Just key) draft) >>= success
              forM_ prepared.missing $ \missing ->
                call ((api identity).upload prepared.uploadId missing ownerToken Nothing (Just key) (source [UploadBytes contents])) >>= success
              let request = PublishRequest prepared.uploadId Nothing Nothing True association
              result <- call ((api identity).publish ownerToken Nothing (Just key) request) >>= success
              pure (result, call ((api identity).publish ownerToken Nothing (Just key) request) >>= success)

        report <- KindID.genKindID @"pub"
        _ <- call ((api report).create ownerToken Nothing (Just "create") (PublicationDraft "Quarterly secret title" Nothing Nothing)) >>= success
        (first, replay) <- publish report "publish-1" "<p>Secret paragraph</p>" (Just (AssociationRequest "mori://fixture/kikan" "events-report"))
        -- Replaying the publish with its original key adds no fact.
        before <- count "hanmoto.public_facts"
        replayed <- replay
        replayed.revision @?= first.revision
        count "hanmoto.public_facts" >>= (@?= before)
        grant <- call ((api report).viewGrant first.revision ownerToken Nothing) >>= success
        share <- call ((api report).createShare ownerToken Nothing (Just "share-1") (ShareDraft Internal (Just first.revision) False (Just "Secret note") Nothing)) >>= success
        shareUrl <- maybe (assertFailure "Expected a share URL") pure share.url
        _ <- call ((api report).revokeShare share.share ownerToken Nothing) >>= success

        Kiroku.withStore (Kiroku.defaultConnectionSettings connection) $ \store -> do
          -- Nothing reaches the outbox until the worker relays the fact log.
          count "keiro.keiro_outbox" >>= (@?= 0)
          relay store >>= (@?= 5)
          relay store >>= (@?= 0)
          count "keiro.keiro_outbox" >>= (@?= 5)
          -- The broker receives the batch, then the worker dies before marking it sent.
          interrupted <- withKafkaPublisher kafka $ \send ->
            publishOnce outbox (\rows -> map (\(identity, _) -> (identity, PublishFailed "interrupted_after_receipt")) <$> send rows) store
          summary <- either (assertFailure . show) pure interrupted
          assertBool "the interrupted pass retried its rows" (summary.retried > 0)
          -- A restarted worker resends the same messages.
          withKafkaPublisher kafka $ \send -> drain (publishOnce outbox send store)
          -- A later current change follows in order.
          (second, _) <- publish report "publish-2" "<p>Second revision</p>" Nothing
          _ <- call ((api report).setCurrent ownerToken Nothing (Just "rollback") (MoveCurrent first.revision Nothing)) >>= success
          relay store >>= (@?= 2)
          withKafkaPublisher kafka $ \send -> drain (publishOnce outbox send store)
          second.sequence @?= 2

        deliveries <- consume brokers topic 12
        let expected =
              [ "PublicationCreated",
                "RevisionPublished",
                "PublicationProjectAssociated",
                "ShareLinkCreated",
                "ShareLinkRevoked",
                "RevisionPublished",
                "CurrentRevisionChanged"
              ]
            unique = nubBy (\a b -> a.messageId == b.messageId) deliveries
        assertBool "the interrupted messages were delivered twice" (length deliveries > length unique)
        map (.eventType) unique @?= expected
        -- The HTTP feed carries the same facts under the same message IDs.
        served <- call (serviceClient.events.list readerToken Nothing (forwardPage 100 Nothing) []) >>= pageSuccess
        map (\edge -> (edge.node.messageId, edge.node.eventType)) served.edges @?= map (\delivery -> (delivery.messageId, delivery.eventType)) unique
        forM_ (zip served.edges unique) $ \(edge, delivery) ->
          Just edge.node.payload @?= fmap FactPayload (decodeStrict delivery.payload)
        -- Every redelivery repeats the original message exactly.
        forM_ deliveries $ \delivery ->
          forM_ [u | u <- unique, u.messageId == delivery.messageId] $ \original -> do
            delivery.payload @?= original.payload
            delivery.eventType @?= original.eventType
        forM_ unique $ \delivery -> delivery.key @?= Just (encodeUtf8 (KindID.toText report))
        payloads <- traverse (either assertFailure pure . eitherDecodeStrict @Value . (.payload)) unique
        forM_ payloads $ \value -> field "actor" value @?= Just (String "owner")
        [field "share" value | (delivery, value) <- zip unique payloads, delivery.eventType `elem` ["ShareLinkCreated", "ShareLinkRevoked"]]
          @?= replicate 2 (Just (String share.share))
        -- No authored bytes, canonical text, title, note, grant or guest token leaves Hanmoto.
        let token = fromMaybe shareUrl (lastSegment shareUrl)
            secrets = ["Secret paragraph", "Quarterly secret title", "Secret note", token, grantToken grant.url]
            wire delivery = decodeUtf8 delivery.payload <> Text.concat [decodeUtf8 name <> decodeUtf8 value | (name, value) <- delivery.headers]
        forM_ [token, grantToken grant.url] $ \credential ->
          assertBool "the credential under test was extracted" (Text.length credential >= 32 && not ("/" `Text.isInfixOf` credential))
        forM_ deliveries $ \delivery ->
          forM_ secrets $ \secret ->
            assertBool ("a delivery leaked " <> Text.unpack secret) (not (secret `Text.isInfixOf` wire delivery))

        let identitiesMap =
              Map.fromList
                [ (KindID.toText report, "<publication>"),
                  (first.revision, "<revision:1>"),
                  (share.share, "<share>")
                ]
            shareFacts =
              [ object ["eventType" .= delivery.eventType, "messageId" .= ("<message-id>" :: Text), "payload" .= normalize identitiesMap value]
              | (delivery, value) <- zip unique payloads,
                delivery.eventType `elem` ["ShareLinkCreated", "ShareLinkRevoked"]
              ]
        accept <- lookupEnv "HANMOTO_ACCEPT_FIXTURES"
        when (isJust accept) $
          Lazy.writeFile fixturePath (encodePretty' defConfig {confIndent = Spaces 2, confCompare = compare} shareFacts <> "\n")
        stored <- eitherDecodeFileStrict fixturePath >>= either assertFailure pure
        stored @?= shareFacts
  where
    relay store = relayFacts 100 store >>= either (assertFailure . show) pure
    drain pass = do
      summary <- pass >>= either (assertFailure . show) pure
      unless (claimedNone summary) (drain pass)
    claimedNone :: OutboxPublishSummary -> Bool
    claimedNone summary = summary.claimed == 0
    field name = \case
      Object fields -> KeyMap.lookup name fields
      _ -> Nothing
    lastSegment url = case reverse (Text.splitOn "/" url) of
      segment : _ | not (Text.null segment) -> Just segment
      _ -> Nothing
    -- Grant URLs have the shape <origin>/~g/<token>/.
    grantToken url = Text.takeWhile (/= '/') (snd (Text.breakOnEnd "/~g/" url))

-- | Read the topic from the start until the expected count or a quiet deadline.
consume :: Text -> Text -> Int -> IO [Delivery]
consume brokers topic expected = do
  suffix <- KindID.toText <$> KindID.genKindID @"group"
  let properties =
        brokersList (BrokerAddress <$> Text.splitOn "," brokers)
          <> groupId (ConsumerGroupId ("hanmoto-test-" <> suffix))
          <> noAutoCommit
          <> logLevel KafkaLogEmerg
  consumer <- newConsumer properties (topics [TopicName topic] <> offsetReset Earliest) >>= either (assertFailure . show) pure
  collected <- fromMaybe [] <$> timeout 60_000_000 (loop consumer [])
  _ <- closeConsumer consumer
  pure collected
  where
    loop consumer acc
      | length acc >= expected = settle consumer acc (3 :: Int)
      | otherwise = poll consumer >>= \next -> loop consumer (acc <> next)
    -- Wait briefly for anything beyond the expected count.
    settle _ acc 0 = pure acc
    settle consumer acc remaining = poll consumer >>= \next -> settle consumer (acc <> next) (remaining - 1)
    poll consumer =
      pollMessage consumer (Timeout 1_000) >>= \case
        Right record -> pure (mapMaybe delivery [record])
        Left _ -> pure []
    delivery record = do
      let headers = headersToList record.crHeaders
      messageId <- decodeUtf8 <$> lookup "keiro-message-id" headers
      eventType <- decodeUtf8 <$> lookup "keiro-event-type" headers
      payload <- record.crValue
      pure (Delivery messageId eventType record.crKey payload headers)

normalize :: Map.Map Text Text -> Value -> Value
normalize known = \case
  Object fields -> Object (KeyMap.mapWithKey (\name value -> if name `elem` ["occurredAt", "expiresAt"] then String "<time>" else normalize known value) fields)
  Array values -> Array (fmap (normalize known) values)
  String text -> String (Map.foldrWithKey Text.replace text known)
  other -> other
