{-# LANGUAGE BlockArguments #-}
{-# LANGUAGE OverloadedLabels #-}

-- | Relay the fact log to Kafka under Shibuya supervision.
--
-- Facts are appended to @hanmoto.public_facts@ by the transactions that commit
-- them (see "Hanmoto.Integration.Events"). This worker copies them into Keiro's
-- outbox from its relay checkpoint, then claims outbox rows, sends them to a
-- Kafka-compatible broker such as Redpanda, and lets Keiro mark them sent,
-- retryable or dead. Without this worker nothing writes the outbox. Delivery is at least once: a consumer deduplicates on the
-- envelope's source and message ID, which stay the same on every retry.
--
-- The shape follows the Danwa publisher in mori://shinzui/danwa
-- (danwa-workers/src/Danwa/Integration/OutboxPublisherWorker.hs), adapted to
-- the Shibuya 0.12 release that Keiro 0.22 depends on.
module Hanmoto.Workers.Outbox
  ( KafkaSettings (..),
    OutboxSettings (..),
    IntegrationPublisher,
    defaultOutboxSettings,
    publishOptions,
    withKafkaPublisher,
    withPublisherTransport,
    publishOnce,
    relayFacts,
    kafkaRelay,
    outboxProcessors,
  )
where

import Control.Concurrent.MVar (isEmptyMVar, newEmptyMVar, readMVar, takeMVar, tryPutMVar)
import Control.Exception (bracket, try)
import Control.Lens ((^.))
import Control.Monad (forM, void)
import Data.Generics.Labels ()
import Data.List (partition)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isNothing)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (getCurrentTime)
import Effectful (Eff, IOE, liftIO, (:>))
import GHC.Clock (getMonotonicTimeNSec)
import Hanmoto.Integration.Events qualified as Integration
import Kafka.Producer
  ( BrokerAddress (..),
    DeliveryReport (..),
    KafkaError,
    KafkaLogLevel (KafkaLogEmerg),
    KafkaProducer,
    ProducePartition (..),
    ProducerRecord (..),
    TopicName (..),
    closeProducer,
    flushProducer,
    newProducer,
    produceMessage',
  )
import Kafka.Producer.ProducerProperties qualified as Properties
import Kafka.Types (headersFromList)
import Keiro.Outbox
  ( BackoffSchedule (ConstantBackoff),
    OrderingPolicy (PerKeyHeadOfLine),
    OutboxId,
    OutboxMaintenanceOptions (..),
    OutboxPublishOptions (..),
    OutboxPublishSummary,
    OutboxRow,
    PublishOutcome (..),
    garbageCollectSent,
    mkOutboxPublishOptions,
    outboxMaintenancePass,
    publishClaimedOutbox,
  )
import Keiro.Outbox.Kafka qualified as Kafka
import Kiroku.Store.Connection (KirokuStore)
import Kiroku.Store.Effect (runStoreIO)
import Kiroku.Store.Error (StoreError)
import Kiroku.Store.Transaction (runTransaction)
import Shibuya.Adapter (Adapter (..))
import Shibuya.App (ProcessorId (..), QueueProcessor, mkProcessor)
import Shibuya.Core.Ack (AckDecision (AckOk))
import Shibuya.Core.AckHandle (AckHandle (..))
import Shibuya.Core.Ingested (DeliveryStatus (..), Ingested (..))
import Shibuya.Core.Types (Envelope (..), MessageId (..))
import Streamly.Data.Stream qualified as Stream
import System.IO (hPutStrLn, stderr)
import System.Timeout (timeout)

type IntegrationPublisher = [OutboxRow] -> IO [(OutboxId, PublishOutcome)]

data KafkaSettings = KafkaSettings
  { brokers :: ![Text],
    -- | Prepended to each envelope destination. Empty in production; tests use
    -- a unique namespace on a shared broker.
    topicPrefix :: !Text
  }

data OutboxSettings = OutboxSettings
  { batchSize :: !Int,
    maxAttempts :: !Int,
    retryDelaySeconds :: !Int,
    publishingTimeoutSeconds :: !Int,
    publishIntervalSeconds :: !Int,
    maintenanceIntervalSeconds :: !Int,
    retentionIntervalSeconds :: !Int,
    retentionDays :: !Int
  }

defaultOutboxSettings :: OutboxSettings
defaultOutboxSettings = OutboxSettings 32 10 2 300 1 60 86_400 7

publishOptions :: OutboxSettings -> OutboxPublishOptions
publishOptions settings =
  either (error . show) id $
    mkOutboxPublishOptions
      OutboxPublishOptions
        { batchSize = settings.batchSize,
          maxAttempts = settings.maxAttempts,
          backoff = ConstantBackoff (fromIntegral settings.retryDelaySeconds),
          -- Per-publication order: the key is the publication ID.
          orderingPolicy = PerKeyHeadOfLine,
          publishingTimeout = fromIntegral settings.publishingTimeoutSeconds,
          tracer = Nothing
        }

-- | Reuse one transport across passes and release it after the fleet stops.
withPublisherTransport ::
  IO transport ->
  (transport -> IO ()) ->
  (transport -> [OutboxRow] -> IO [PublishOutcome]) ->
  (IntegrationPublisher -> IO a) ->
  IO a
withPublisherTransport acquire release send run =
  bracket acquire release (run . publishInOrder . send)

-- | Send at most one row per (source, key) in a round, so a failed head never
-- lets a later fact for the same publication overtake it. Keiro returns the
-- rows behind a failed head without charging them an attempt.
publishInOrder :: ([OutboxRow] -> IO [PublishOutcome]) -> IntegrationPublisher
publishInOrder send rows = do
  start <- getMonotonicTimeNSec
  rounds (start + 15_000_000_000) (unkeyed <> heads groups) groups
  where
    (unkeyed, keyed) = partition (isNothing . rowKey) rows
    groups = Map.fromListWith (<>) [(key, row :| []) | row <- reverse keyed, Just key <- [rowKey row]]
    rowKey row = let event = row ^. #event in (event ^. #source,) <$> (event ^. #key)
    heads = map (\(row :| _) -> row) . Map.elems

    rounds _ [] _ = pure []
    rounds deadline ready remaining = do
      now <- getMonotonicTimeNSec
      let micros = fromIntegral ((deadline - min deadline now) `div` 1000)
      delivered <- timeout micros (send ready)
      let results = zip ready (fromMaybe [] delivered <> repeat (PublishFailed "kafka_delivery_deadline"))
          next =
            Map.fromList
              [ (key, nextRow :| later)
              | (row, outcome) <- results,
                case outcome of PublishFailed _ -> False; _ -> True,
                Just key <- [rowKey row],
                Just (_ :| (nextRow : later)) <- [Map.lookup key remaining]
              ]
      rest <- rounds deadline (heads next) next
      pure ([(row ^. #outboxId, outcome) | (row, outcome) <- results] <> rest)

-- | Open an idempotent Kafka producer for the lifetime of the action.
withKafkaPublisher :: KafkaSettings -> (IntegrationPublisher -> IO a) -> IO a
withKafkaPublisher settings = withPublisherTransport acquire closeProducer (sendRows settings)
  where
    acquire = do
      producer <-
        try @KafkaError $
          newProducer
            ( Properties.brokersList (BrokerAddress <$> settings.brokers)
                <> Properties.extraProp "enable.idempotence" "true"
                <> Properties.extraProp "message.timeout.ms" "10000"
                <> Properties.logLevel KafkaLogEmerg
            )
      case producer of
        Right (Right connected) -> pure connected
        _ -> ioError (userError "kafka_producer_initialization_failed")

sendRows :: KafkaSettings -> KafkaProducer -> [OutboxRow] -> IO [PublishOutcome]
sendRows settings producer rows = do
  pending <- forM rows \row -> do
    let record = Kafka.outboxRowToKafkaRecord row
    report <- newEmptyMVar
    let message =
          ProducerRecord
            { prTopic = TopicName (settings.topicPrefix <> record ^. #topic),
              prPartition = UnassignedPartition,
              prKey = record ^. #key,
              prValue = Just (record ^. #payload),
              prHeaders = headersFromList (record ^. #headers)
            }
    queued <- try @KafkaError (produceMessage' producer message (void . tryPutMVar report))
    pure case queued of
      Right (Right ()) -> do
        -- The batch deadline in publishInOrder bounds this wait.
        delivered <- readMVar report
        pure case delivered of
          DeliverySuccess {} -> PublishSucceeded
          _ -> PublishFailed "kafka_delivery_failed"
      _ -> pure (PublishFailed "kafka_enqueue_failed")
  flushProducer producer
  sequence pending

-- | The relay checkpoint name of the Kafka carrier.
kafkaRelay :: Text
kafkaRelay = "kafka"

-- | Copy up to the given number of facts into the outbox, one per transaction,
-- and report how many were copied.
relayFacts :: Int -> KirokuStore -> IO (Either StoreError Int)
relayFacts limit store = go 0
  where
    go copied
      | copied >= limit = pure (Right copied)
      | otherwise =
          runStoreIO store (runTransaction (Integration.relayNextFactTx kafkaRelay)) >>= \case
            Left failure -> pure (Left failure)
            Right True -> go (copied + 1)
            Right False -> pure (Right copied)

-- | One claim-and-publish pass.
publishOnce :: OutboxSettings -> IntegrationPublisher -> KirokuStore -> IO (Either StoreError OutboxPublishSummary)
publishOnce settings publish store = runStoreIO store (publishClaimedOutbox (liftIO . publish) (publishOptions settings) Nothing)

-- | Publishing, stuck-row recovery and sent-row retention, each on its own tick.
outboxProcessors ::
  (IOE :> es) =>
  OutboxSettings ->
  IntegrationPublisher ->
  KirokuStore ->
  Eff es [(ProcessorId, QueueProcessor es)]
outboxProcessors settings publish store =
  sequence
    [ periodic "hanmoto-fact-relay" settings.publishIntervalSeconds (relayFacts 1_000 store),
      periodic "hanmoto-outbox-publisher" settings.publishIntervalSeconds (publishOnce settings publish store),
      periodic
        "hanmoto-outbox-maintenance"
        settings.maintenanceIntervalSeconds
        ( runStoreIO store $
            outboxMaintenancePass
              OutboxMaintenanceOptions {maxAttempts = settings.maxAttempts, publishingTimeout = fromIntegral settings.publishingTimeoutSeconds}
              Nothing
        ),
      periodic
        "hanmoto-outbox-retention"
        settings.retentionIntervalSeconds
        (runStoreIO store (liftIO getCurrentTime >>= garbageCollectSent (fromIntegral settings.retentionDays * 86_400)))
    ]
  where
    periodic :: (IOE :> es) => Text -> Int -> IO (Either StoreError b) -> Eff es (ProcessorId, QueueProcessor es)
    periodic name seconds action = do
      closed <- liftIO newEmptyMVar
      completed <- liftIO newEmptyMVar
      let ackTick = liftIO (void (tryPutMVar completed ()))
          -- Keep at most one tick in flight. Closing wakes both waits.
          next first = liftIO do
            open <-
              if first
                then isEmptyMVar closed
                else do
                  takeMVar completed
                  isNothing <$> timeout (seconds * 1_000_000) (readMVar closed)
            pure (if open then Just (tick name ackTick, False) else Nothing)
          close = liftIO do
            void (tryPutMVar closed ())
            void (tryPutMVar completed ())
          adapter =
            Adapter
              { adapterName = name,
                source = Stream.unfoldrM next True,
                shutdown = close
              }
      pure (ProcessorId name, mkProcessor adapter (\_ -> runTick name action))

    runTick name action = liftIO do
      outcome <- timeout 20_000_000 action
      case outcome of
        Just (Right _) -> pure ()
        Just (Left _) -> hPutStrLn stderr (Text.unpack name <> " store operation failed")
        Nothing -> hPutStrLn stderr (Text.unpack name <> " store operation timed out")
      pure AckOk

tick :: Text -> Eff es () -> Ingested es ()
tick name ackTick =
  Ingested
    { envelope =
        Envelope
          { messageId = MessageId name,
            cursor = Nothing,
            partition = Nothing,
            enqueuedAt = Nothing,
            traceContext = Nothing,
            headers = Nothing,
            attempt = Nothing,
            attributes = mempty,
            payload = ()
          },
      ack = AckHandle (\_ -> ackTick),
      lease = Nothing,
      deliveryStatus = pure DeliveryCurrent
    }
