{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Publication.Storage.Publish
  ( Publisher (..),
    PublishFailure (..),
    PreparedRevision (..),
    prepareRevision,
    stageFile,
    publishRevision,
    withdrawRevision,
    withdrawRevisionAudited,
    erasePublication,
    erasePublicationAudited,
    sweepStorage,
    readCanonicalText,
    ThumbnailClaim (..),
    StoredThumbnail (..),
    claimThumbnail,
    storeThumbnail,
    failThumbnail,
    returnThumbnail,
    readThumbnail,
    cleanThumbnails,
  )
where

import Control.Exception (bracket)
import Control.Monad (forM, forM_, unless, when)
import Control.Monad.Trans.Class (lift)
import Control.Monad.Trans.Except (ExceptT (..), catchE, runExceptT, throwE)
import Data.Aeson (FromJSON, Value, object, (.=))
import Data.Aeson qualified as Json
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (atomicModifyIORef', newIORef)
import Data.KindID qualified as KindID
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Maybe (catMaybes)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Encoding
import Data.Time (UTCTime)
import Data.Word (Word64)
import Effectful (Eff, UnliftStrategy (SeqUnlift), liftIO, withEffToIO, (:>))
import Hanmoto.Publication.Identity
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Revision
import Hanmoto.Publication.Storage
import Hanmoto.Publication.Storage.TextMap (CanonicalText, canonicalText)
import Hanmoto.Publication.Store
import Hanmoto.Publication.Thumbnail (validThumbnail)
import Hasql.Connection qualified as Connection
import Hasql.Connection.Settings qualified as Connection
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Session qualified as Session
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)

data Publisher = Publisher
  { reader :: !ObjectReader,
    writer :: !ObjectWriter,
    database :: !Connection.Settings,
    limits :: !ManifestLimits,
    maxManifestBytes :: !Word64
  }

data PublishFailure
  = InvalidManifest !ManifestError
  | ManifestTooLong
  | StorageFailure !StorageFailure
  | DomainFailure !PublicationFailure
  | AttemptMissing
  | AttemptConflict
  | AttemptExpired
  | FileNotDeclared
  | InvalidEntryText !Text
  | CleanupPending !PublicationResult !PublishFailure
  | CouldNotLockStorage
  | InvalidThumbnail
  deriving stock (Eq, Show)

data PreparedRevision = PreparedRevision
  { uploadId :: !UploadId,
    revisionId :: !RevisionId,
    missing :: ![Sha256]
  }
  deriving stock (Eq, Show)

data Attempt = Attempt
  { uploadId :: !UploadId,
    revisionId :: !RevisionId,
    manifest :: !Text,
    manifestGeneration :: !(Maybe Generation),
    completed :: !Bool,
    committed :: !Bool,
    expired :: !Bool
  }

data Cleanup = Cleanup !PublicationId !RevisionId !Generation

type Publish es a = ExceptT PublishFailure (Eff es) a

prepareRevision ::
  (PublicationEffects es) =>
  Publisher -> PublicationId -> CommandActor -> OperationKey -> Manifest -> Eff es (Either PublishFailure PreparedRevision)
prepareRevision publisher publication actor key manifest =
  runExceptT $ withPublicationLock publisher publication $ do
    either (throwE . InvalidManifest) pure (checkLimits publisher.limits manifest)
    let canonical = encodeManifest manifest
    when (toInteger (Lazy.length canonical) > toInteger publisher.maxManifestBytes) (throwE ManifestTooLong)
    state <- lift (readPublication publication)
    case state of
      Nothing -> throwE (DomainFailure PublicationMissing)
      Just (view, _) -> unless (view.status == Active) (throwE (DomainFailure (InvalidLifecycle view.status)))
    upload <- liftIO (KindID.genKindID @"upload")
    revision <- liftIO newRevisionId
    let text = Encoding.decodeUtf8 (Lazy.toStrict canonical)
        scope = attemptScope publication actor key
    attempt <- sql $ do
      write
        """
        INSERT INTO hanmoto.publish_attempts (upload_id, publication_id, actor, operation_key, revision_id, manifest)
        SELECT upload, publication, actor, operation, revision, manifest
        FROM jsonb_to_record($1) AS value(upload text, publication text, actor text, operation text, revision text, manifest text)
        ON CONFLICT (publication_id, actor, operation_key) DO NOTHING
        """
        ( object
            [ "upload" .= KindID.toText upload,
              "publication" .= KindID.toText publication,
              "actor" .= actor.principal,
              "operation" .= operationKeyText key,
              "revision" .= revisionIdText revision,
              "manifest" .= text
            ]
        )
      queryAttempt scope
    selected <- maybe (throwE AttemptMissing) pure attempt
    when selected.expired (throwE AttemptExpired)
    unless (selected.manifest == text) (throwE AttemptConflict)
    missing <-
      if selected.completed
        then pure []
        else catMaybes <$> forM (manifestDigests manifest) (missingDigest publisher)
    pure (PreparedRevision selected.uploadId selected.revisionId missing)

stageFile ::
  (PublicationEffects es) =>
  Publisher ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  UploadId ->
  Sha256 ->
  BodyReader ->
  Eff es (Either PublishFailure ObjectInfo)
stageFile publisher publication actor key upload digest source =
  runExceptT $ withPublicationLock publisher publication $ do
    attempt <- getAttempt publication actor key upload
    when (attempt.expired || attempt.completed) (throwE AttemptExpired)
    manifest <- decodeAttempt attempt
    entry <- maybe (throwE FileNotDeclared) pure (find ((== digest) . (.sha256Digest)) (manifestFiles manifest))
    store (publisher.writer.createObject (stagingKey upload digest) (sizeBytes entry.size) source)

publishRevision ::
  (PublicationEffects es) =>
  Publisher ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  UploadId ->
  RevisionMetadata ->
  ExpectedCurrent ->
  Bool ->
  Eff es (Either PublishFailure PublicationResult)
publishRevision publisher publication actor key upload metadata expected setCurrent =
  runExceptT $ withPublicationLock publisher publication $ do
    attempt <- getAttempt publication actor key upload
    manifest <- decodeAttempt attempt
    let verified = VerifiedRevision attempt.revisionId manifest
        mutation = PublishRevision verified metadata expected setCurrent
    receipt <- lift (lookupPublicationReceipt publication actor key mutation)
    case receipt of
      Just result -> do
        replayed <- either (throwE . DomainFailure) pure result
        cleanupBestEffort publisher publication attempt manifest
        pure replayed
      Nothing -> do
        when (attempt.expired || attempt.completed) (throwE AttemptExpired)
        either (throwE . InvalidManifest) pure (checkLimits publisher.limits manifest)
        withLocks publisher (map digestLock (manifestDigests manifest)) $ do
          forM_ (manifestFiles manifest) (verifyFile publisher upload)
          entry <- loadEntryText publisher manifest
          manifestInfo <- ensureManifest publisher publication attempt.revisionId manifest
          let generation = generationText manifestInfo.generation
          sql $
            write
              """
              UPDATE hanmoto.publish_attempts AS a SET manifest_generation = value.generation
              FROM jsonb_to_record($1) AS value(upload text, generation text)
              WHERE a.upload_id = value.upload
              """
              (object ["upload" .= KindID.toText upload, "generation" .= generation])
          result <- lift $ submitPublicationWith publication actor key mutation $ \written ->
            finishAttempt publication attempt generation entry written.changed
          case result of
            Right committed -> do
              let final = attempt {manifestGeneration = Just manifestInfo.generation, completed = True, committed = committed.changed}
              cleanupBestEffort publisher publication final manifest
              pure committed
            Left failure -> do
              tryCleanup (deleteMatching publisher (manifestKey publication attempt.revisionId) manifestInfo.generation)
              throwE (DomainFailure failure)

verifyFile :: (PublicationEffects es) => Publisher -> UploadId -> ManifestFile -> Publish es ()
verifyFile publisher upload file = do
  let key = stagingKey upload file.sha256Digest
  staged <- liftIO (publisher.reader.inspectObject key)
  case staged of
    Right objectInfo -> do
      _ <- store (verifyAndPromote publisher.reader publisher.writer upload file objectInfo.generation)
      pure ()
    Left (MissingObject _) ->
      store (verifyStoredFile publisher.reader (blobKey file.sha256Digest) Nothing file)
    Left failure -> throwE (StorageFailure failure)

loadEntryText :: (PublicationEffects es) => Publisher -> Manifest -> Publish es CanonicalText
loadEntryText publisher manifest = do
  entry <- maybe (throwE FileNotDeclared) pure (find ((== entryPath manifest) . (.path)) (manifestFiles manifest))
  result <- store $ readBlob publisher.reader entry.sha256Digest $ \_ source ->
    readBytes (sizeBytes entry.size) source
  body <- maybe (throwE (StorageFailure (SizeMismatch entry.path))) pure result
  either (throwE . InvalidEntryText) pure (canonicalText body)

readBytes :: Word64 -> BodyReader -> IO (Maybe Bytes.ByteString)
readBytes expected source = go 0 []
  where
    go count chunks = do
      part <- source
      let next = count + toInteger (Bytes.length part)
      if Bytes.null part
        then pure $ if count == toInteger expected then Just (Bytes.concat (reverse chunks)) else Nothing
        else
          if next > toInteger expected
            then pure Nothing
            else go next (part : chunks)

ensureManifest :: (PublicationEffects es) => Publisher -> PublicationId -> RevisionId -> Manifest -> Publish es ObjectInfo
ensureManifest publisher publication revision manifest = do
  result <- liftIO (writeManifest publisher.writer publisher.maxManifestBytes publication revision manifest)
  case result of
    Right info -> pure info
    Left (AlreadyExists objectKey) -> do
      (info, existing) <- store (readManifest publisher.reader publisher.maxManifestBytes publication revision)
      if manifest == existing
        then pure info
        else throwE (StorageFailure (InvalidStoredObject objectKey))
    Left failure -> throwE (StorageFailure failure)

finishAttempt :: PublicationId -> Attempt -> Text -> CanonicalText -> Bool -> Tx.Transaction ()
finishAttempt publication attempt generation entry changed = do
  let value =
        object
          [ "upload" .= KindID.toText attempt.uploadId,
            "publication" .= KindID.toText publication,
            "revision" .= revisionIdText attempt.revisionId,
            "generation" .= generation,
            "changed" .= changed,
            "entry" .= entry
          ]
  write
    """
    UPDATE hanmoto.publish_attempts AS a SET completed = true, committed = value.changed, manifest_generation = value.generation
    FROM jsonb_to_record($1) AS value(upload text, generation text, changed boolean)
    WHERE a.upload_id = value.upload
    """
    value
  when changed $ do
    write
      """
      INSERT INTO hanmoto.revision_text_maps (publication_id, revision_id, text_map)
      SELECT publication, revision, entry FROM jsonb_to_record($1) AS value(publication text, revision text, entry jsonb)
      """
      value
    write
      """
      INSERT INTO hanmoto.revision_thumbnails (publication_id, revision_id, requested_at)
      SELECT publication, revision, clock_timestamp()
      FROM jsonb_to_record($1) AS value(publication text, revision text)
      ON CONFLICT DO NOTHING
      """
      value

withdrawRevision ::
  (PublicationEffects es) =>
  Publisher ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  RevisionId ->
  Text ->
  Maybe RevisionId ->
  Eff es (Either PublishFailure PublicationResult)
withdrawRevision = withdrawRevisionAudited False

withdrawRevisionAudited ::
  (PublicationEffects es) =>
  Bool ->
  Publisher ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  RevisionId ->
  Text ->
  Maybe RevisionId ->
  Eff es (Either PublishFailure PublicationResult)
withdrawRevisionAudited administrative publisher publication actor key revision reason replacement =
  retireRevisions administrative publisher publication actor key (WithdrawRevision revision reason replacement) (Just revision)

erasePublication ::
  (PublicationEffects es) =>
  Publisher ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  Eff es (Either PublishFailure PublicationResult)
erasePublication = erasePublicationAudited False

erasePublicationAudited ::
  (PublicationEffects es) =>
  Bool ->
  Publisher ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  Eff es (Either PublishFailure PublicationResult)
erasePublicationAudited administrative publisher publication actor key =
  retireRevisions administrative publisher publication actor key ErasePublication Nothing

retireRevisions ::
  (PublicationEffects es) =>
  Bool ->
  Publisher ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  PublicationMutation ->
  Maybe RevisionId ->
  Eff es (Either PublishFailure PublicationResult)
retireRevisions administrative publisher publication actor key mutation revision =
  runExceptT $ withPublicationLock publisher publication $ do
    let value = object ["publication" .= KindID.toText publication, "revision" .= fmap revisionIdText revision]
    result <- lift $ submitPublicationAudited administrative publication actor key mutation $ \_ -> do
      write
        """
        INSERT INTO hanmoto.manifest_cleanup (publication_id, revision_id, generation)
        SELECT a.publication_id, a.revision_id, a.manifest_generation
        FROM hanmoto.publish_attempts a
        CROSS JOIN jsonb_to_record($1) AS value(publication text, revision text)
        WHERE a.publication_id = value.publication AND a.committed
          AND (value.revision IS NULL OR a.revision_id = value.revision)
        ON CONFLICT (publication_id, revision_id) DO NOTHING
        """
        value
      write
        """
        DELETE FROM hanmoto.revision_text_maps AS t
        USING jsonb_to_record($1) AS value(publication text, revision text)
        WHERE t.publication_id = value.publication AND (value.revision IS NULL OR t.revision_id = value.revision)
        """
        value
      write
        """
        WITH retired AS (
          DELETE FROM hanmoto.revision_thumbnails t
          USING jsonb_to_record($1) AS value(publication text, revision text)
          WHERE t.publication_id = value.publication AND (value.revision IS NULL OR t.revision_id = value.revision)
          RETURNING t.publication_id, t.revision_id
        )
        INSERT INTO hanmoto.thumbnail_cleanup SELECT * FROM retired ON CONFLICT DO NOTHING
        """
        value
      when (revision == Nothing) $
        write
          """
          UPDATE hanmoto.publish_attempts AS a SET expired = true
          FROM jsonb_to_record($1) AS value(publication text)
          WHERE a.publication_id = value.publication
          """
          value
    retired <- either (throwE . DomainFailure) pure result
    cleanup <- sql (pendingManifests (Just publication))
    outcomes <- lift $ traverse (runExceptT . deleteManifest publisher) cleanup
    thumbnails <- lift $ runExceptT (drainPublicationThumbnails publisher publication)
    case [failure | Left failure <- (() <$ thumbnails) : outcomes] of
      failure : _ -> throwE (CleanupPending retired failure)
      [] -> pure retired

-- | Sweep an age-bounded set of attempts and deletion jobs, then reclaim blobs.
-- All processes use the same publication and digest advisory lock names.
sweepStorage :: (PublicationEffects es) => Publisher -> UTCTime -> Eff es (Either PublishFailure ())
sweepStorage publisher expiredBefore = runExceptT $ do
  _ <- ExceptT (cleanThumbnails publisher Nothing)
  removals <- sql (pendingManifests Nothing)
  forM_ removals $ \removal@(Cleanup publication _ _) ->
    withPublicationLock publisher publication (deleteManifest publisher removal)
  candidates <-
    sql $
      Tx.statement (Json.toJSON expiredBefore) $
        statement
          """
          SELECT publication_id, upload_id FROM hanmoto.publish_attempts
          WHERE (cleaned_at IS NULL AND (created_at < ($1 #>> '{}')::timestamptz OR expired))
             OR (expired AND manifest <> '')
          ORDER BY created_at LIMIT 100
          """
          (Dec.rowList ((,) <$> Dec.column (Dec.nonNullable publicationIdColumn) <*> Dec.column (Dec.nonNullable uploadIdColumn)))
  forM_ candidates $ \(publication, upload) ->
    withPublicationLock publisher publication $ do
      attempt <- sql (queryUpload upload)
      forM_ attempt $ \existing ->
        unless (Text.null existing.manifest) $ do
          manifest <- decodeAttempt existing
          cleanupAttempt publisher publication existing manifest
          when (existing.expired || not existing.completed) $
            sql $
              write
                "UPDATE hanmoto.publish_attempts SET manifest = '', expired = true WHERE upload_id = ($1 #>> '{}')"
                (Json.toJSON (KindID.toText upload))
  blobs <- store publisher.writer.listBlobs
  forM_ blobs $ \(digest, info) ->
    withLocks publisher [digestLock digest] $ do
      referenced <-
        sql $
          Tx.statement (Json.toJSON (digestText digest)) $
            statement
              "SELECT EXISTS (SELECT 1 FROM hanmoto.blob_references WHERE digest = ($1 #>> '{}'))"
              (Dec.singleRow (Dec.column (Dec.nonNullable Dec.bool)))
      unless referenced (deleteMatching publisher (blobKey digest) info.generation)

readCanonicalText ::
  (Store :> es) => PublicationId -> RevisionId -> Eff es (Maybe CanonicalText)
readCanonicalText publication revision =
  runTransaction $
    Tx.statement (object ["publication" .= KindID.toText publication, "revision" .= revisionIdText revision]) $
      statement
        """
        SELECT t.text_map FROM hanmoto.revision_text_maps t
        CROSS JOIN jsonb_to_record($1) AS value(publication text, revision text)
        WHERE (t.publication_id, t.revision_id) = (value.publication, value.revision)
        """
        (Dec.rowMaybe (Dec.column (Dec.nonNullable jsonValue)))

cleanupBestEffort :: (PublicationEffects es) => Publisher -> PublicationId -> Attempt -> Manifest -> Publish es ()
cleanupBestEffort publisher publication attempt manifest =
  tryCleanup (cleanupAttempt publisher publication attempt manifest)

cleanupAttempt :: (PublicationEffects es) => Publisher -> PublicationId -> Attempt -> Manifest -> Publish es ()
cleanupAttempt publisher publication attempt manifest = do
  unless attempt.committed $
    case attempt.manifestGeneration of
      Just generation -> deleteMatching publisher (manifestKey publication attempt.revisionId) generation
      Nothing -> do
        existing <- liftIO (readManifest publisher.reader publisher.maxManifestBytes publication attempt.revisionId)
        case existing of
          Left (MissingObject _) -> pure ()
          Left failure -> throwE (StorageFailure failure)
          Right (info, stored)
            | stored == manifest -> deleteMatching publisher (manifestKey publication attempt.revisionId) info.generation
            | otherwise -> throwE (StorageFailure (InvalidStoredObject (manifestKey publication attempt.revisionId)))
  forM_ (manifestDigests manifest) (removeIfPresent publisher . stagingKey attempt.uploadId)
  sql $
    write
      "UPDATE hanmoto.publish_attempts SET cleaned_at = clock_timestamp() WHERE upload_id = ($1 #>> '{}')"
      (Json.toJSON (KindID.toText attempt.uploadId))

removeIfPresent :: (PublicationEffects es) => Publisher -> ObjectKey -> Publish es ()
removeIfPresent publisher key = do
  info <- liftIO (publisher.reader.inspectObject key)
  case info of
    Left (MissingObject _) -> pure ()
    Left failure -> throwE (StorageFailure failure)
    Right objectInfo -> do
      deleteMatching publisher key objectInfo.generation

deleteMatching :: (PublicationEffects es) => Publisher -> ObjectKey -> Generation -> Publish es ()
deleteMatching publisher key generation = do
  removed <- liftIO (publisher.writer.deleteObject key generation)
  case removed of
    Left (GenerationChanged _) -> pure ()
    Left failure -> throwE (StorageFailure failure)
    Right _ -> pure ()

pendingManifests :: Maybe PublicationId -> Tx.Transaction [Cleanup]
pendingManifests publication =
  Tx.statement (Json.toJSON (KindID.toText <$> publication)) $
    statement
      """
      SELECT publication_id, revision_id, generation
      FROM hanmoto.manifest_cleanup
      WHERE ($1 #>> '{}') IS NULL OR publication_id = ($1 #>> '{}')
      ORDER BY publication_id, revision_id
      LIMIT (CASE WHEN ($1 #>> '{}') IS NULL THEN 100 ELSE NULL END)
      """
      ( Dec.rowList
          ( Cleanup
              <$> Dec.column (Dec.nonNullable publicationIdColumn)
              <*> Dec.column (Dec.nonNullable revisionIdColumn)
              <*> (Generation <$> Dec.column (Dec.nonNullable Dec.text))
          )
      )

deleteManifest :: (PublicationEffects es) => Publisher -> Cleanup -> Publish es ()
deleteManifest publisher (Cleanup publication revision generation) = do
  _ <- store (publisher.writer.deleteObject (manifestKey publication revision) generation)
  sql $
    write
      """
      DELETE FROM hanmoto.manifest_cleanup AS queue
      USING jsonb_to_record($1) AS value(publication text, revision text, generation text)
      WHERE (queue.publication_id, queue.revision_id, queue.generation) = (value.publication, value.revision, value.generation)
      """
      (object ["publication" .= KindID.toText publication, "revision" .= revisionIdText revision, "generation" .= generationText generation])

missingDigest :: (PublicationEffects es) => Publisher -> Sha256 -> Publish es (Maybe Sha256)
missingDigest publisher digest = do
  existing <- liftIO (publisher.reader.inspectObject (blobKey digest))
  case existing of
    Right _ -> pure Nothing
    Left (MissingObject _) -> pure (Just digest)
    Left failure -> throwE (StorageFailure failure)

manifestDigests :: Manifest -> [Sha256]
manifestDigests = Set.toAscList . Set.fromList . map (.sha256Digest) . manifestFiles

getAttempt :: (PublicationEffects es) => PublicationId -> CommandActor -> OperationKey -> UploadId -> Publish es Attempt
getAttempt publication actor key upload = do
  result <- sql (queryAttempt (attemptScope publication actor key))
  case result of
    Just attempt | attempt.uploadId == upload -> pure attempt
    _ -> throwE AttemptMissing

decodeAttempt :: Attempt -> Publish es Manifest
decodeAttempt attempt =
  either (const (throwE AttemptExpired)) pure (decodeCanonicalManifest (Lazy.fromStrict (Encoding.encodeUtf8 attempt.manifest)))

attemptScope :: PublicationId -> CommandActor -> OperationKey -> Value
attemptScope publication actor key =
  object ["publication" .= KindID.toText publication, "actor" .= actor.principal, "operation" .= operationKeyText key]

queryAttempt :: Value -> Tx.Transaction (Maybe Attempt)
queryAttempt request =
  Tx.statement request $
    statement
      """
      SELECT a.upload_id, a.revision_id, a.manifest, a.manifest_generation, a.completed, a.committed, a.expired
      FROM hanmoto.publish_attempts a
      CROSS JOIN jsonb_to_record($1) AS value(publication text, actor text, operation text)
      WHERE (a.publication_id, a.actor, a.operation_key) = (value.publication, value.actor, value.operation)
      """
      attemptRow

queryUpload :: UploadId -> Tx.Transaction (Maybe Attempt)
queryUpload upload =
  Tx.statement (Json.toJSON (KindID.toText upload)) $
    statement
      "SELECT upload_id, revision_id, manifest, manifest_generation, completed, committed, expired FROM hanmoto.publish_attempts WHERE upload_id = ($1 #>> '{}')"
      attemptRow

attemptRow :: Dec.Result (Maybe Attempt)
attemptRow =
  Dec.rowMaybe $
    Attempt
      <$> Dec.column (Dec.nonNullable uploadIdColumn)
      <*> Dec.column (Dec.nonNullable revisionIdColumn)
      <*> Dec.column (Dec.nonNullable Dec.text)
      <*> (fmap Generation <$> Dec.column (Dec.nullable Dec.text))
      <*> Dec.column (Dec.nonNullable Dec.bool)
      <*> Dec.column (Dec.nonNullable Dec.bool)
      <*> Dec.column (Dec.nonNullable Dec.bool)

publicationIdColumn :: Dec.Value PublicationId
publicationIdColumn = Dec.refine (first (Text.pack . show) . KindID.parseText) Dec.text

uploadIdColumn :: Dec.Value UploadId
uploadIdColumn = Dec.refine (first (Text.pack . show) . KindID.parseText) Dec.text

revisionIdColumn :: Dec.Value RevisionId
revisionIdColumn = Dec.refine parseRevisionId Dec.text

generationText :: Generation -> Text
generationText (Generation value) = value

statement :: Text -> Dec.Result a -> Statement Value a
statement command = preparable command (Enc.param (Enc.nonNullable Enc.jsonb))

write :: Text -> Value -> Tx.Transaction ()
write command payload = Tx.statement payload (statement command Dec.noResult)

jsonValue :: (FromJSON a) => Dec.Value a
jsonValue = Dec.refine parse Dec.jsonb
  where
    parse value = case Json.fromJSON value of
      Json.Success decoded -> Right decoded
      Json.Error message -> Left (Text.pack message)

sql :: (Store :> es) => Tx.Transaction a -> Publish es a
sql = lift . runTransaction

store :: (PublicationEffects es) => IO (Either StorageFailure a) -> Publish es a
store action = ExceptT (first StorageFailure <$> liftIO action)

tryCleanup :: Publish es () -> Publish es ()
tryCleanup action = catchE action (const (pure ()))

digestLock :: Sha256 -> Text
digestLock digest = "hanmoto:blob:" <> digestText digest

withPublicationLock :: (PublicationEffects es) => Publisher -> PublicationId -> Publish es a -> Publish es a
withPublicationLock publisher publication = withLocks publisher ["hanmoto:publication:" <> KindID.toText publication]

withLocks :: (PublicationEffects es) => Publisher -> [Text] -> Publish es a -> Publish es a
withLocks publisher keys action =
  ExceptT $ withEffToIO SeqUnlift $ \run ->
    bracket
      (Connection.acquire (publisher.database <> Connection.other "connect_timeout" "5"))
      (either (const (pure ())) Connection.release)
      $ \case
        Left _ -> pure (Left CouldNotLockStorage)
        Right connection -> do
          locked <- Connection.use connection $ do
            Session.statement () (preparable "SET lock_timeout = '5s'" Enc.noParams Dec.noResult)
            forM_ keys $ \key ->
              Session.statement key $
                preparable
                  "SELECT pg_advisory_lock(hashtextextended($1, 0))"
                  (Enc.param (Enc.nonNullable Enc.text))
                  Dec.noResult
          case locked of
            Left _ -> pure (Left CouldNotLockStorage)
            Right () -> run (runExceptT action)

data ThumbnailClaim = ThumbnailClaim
  { publication :: !PublicationId,
    revision :: !RevisionId,
    attempt :: !Int,
    claimId :: !Text
  }
  deriving stock (Eq, Show)

data StoredThumbnail = StoredThumbnail
  { generation :: !Generation,
    digest :: !Text,
    bytes :: !Word64,
    highResolution :: !Bool
  }
  deriving stock (Eq, Show)

claimThumbnail ::
  (PublicationEffects es) => Publisher -> Text -> Eff es (Either PublishFailure (Maybe ThumbnailClaim))
claimThumbnail publisher nonce = runExceptT select
  where
    select = do
      chosen <-
        sql $
          Tx.statement Json.Null $
            statement
              """
              SELECT publication_id FROM hanmoto.revision_thumbnails
              WHERE (state = 'pending' OR (state = 'ready' AND refresh_pending))
                AND next_attempt_at <= clock_timestamp() AND $1::jsonb IS NOT NULL
              ORDER BY requested_at DESC, publication_id, revision_id LIMIT 1
              """
              (Dec.rowMaybe (Dec.column (Dec.nonNullable publicationIdColumn)))
      case chosen of
        Nothing -> pure Nothing
        Just publication -> do
          result <-
            withPublicationLock publisher publication $
              sql $
                Tx.statement (object ["publication" .= KindID.toText publication, "claim" .= nonce]) $
                  statement
                    """
                    WITH eligible AS (
                      SELECT t.publication_id, t.revision_id
                      FROM hanmoto.revision_thumbnails t
                      WHERE t.publication_id = ($1->>'publication')
                        AND (t.state = 'pending' OR (t.state = 'ready' AND t.refresh_pending))
                        AND t.next_attempt_at <= clock_timestamp()
                      ORDER BY t.requested_at DESC, t.revision_id LIMIT 1 FOR UPDATE SKIP LOCKED
                    )
                    UPDATE hanmoto.revision_thumbnails t
                    SET attempts = t.attempts + 1, claim_id = $1->>'claim',
                        next_attempt_at = clock_timestamp() + interval '2 minutes' * power(2, least(t.attempts, 4))
                    FROM eligible e WHERE (t.publication_id, t.revision_id) = (e.publication_id, e.revision_id)
                    RETURNING t.revision_id, t.attempts
                    """
                    (Dec.rowMaybe ((,) <$> Dec.column (Dec.nonNullable revisionIdColumn) <*> Dec.column (Dec.nonNullable Dec.int4)))
          case result of
            Just (revision, count) -> pure (Just (ThumbnailClaim publication revision (fromIntegral count) nonce))
            Nothing -> select

thumbnailIdentity :: PublicationId -> RevisionId -> [(Text, Text)]
thumbnailIdentity publication revision =
  [("publication", KindID.toText publication), ("revision", revisionIdText revision)]

claimPayload :: ThumbnailClaim -> [(Text, Text)]
claimPayload claim = ("claim", claim.claimId) : thumbnailIdentity claim.publication claim.revision

-- All ready transitions run under the same advisory lock as retirement and cleanup.
storeThumbnail ::
  (PublicationEffects es) => Publisher -> ThumbnailClaim -> ByteString -> Eff es (Either PublishFailure Bool)
storeThumbnail publisher claim bytes = runExceptT $ withPublicationLock publisher claim.publication $ do
  let key = thumbnailKey claim.publication claim.revision
  current <-
    sql $
      Tx.statement (Json.toJSON (Map.fromList (claimPayload claim))) $
        statement
          """
          SELECT 1 FROM hanmoto.revision_thumbnails
          WHERE publication_id = $1->>'publication' AND revision_id = $1->>'revision'
            AND claim_id = $1->>'claim'
          """
          (Dec.rowMaybe (Dec.column (Dec.nonNullable Dec.int4)))
  case current of
    Nothing -> pure False
    Just _ -> do
      unless (validThumbnail bytes) (throwE InvalidThumbnail)
      deleteThumbnailObject publisher key
      source <- liftIO (newIORef bytes)
      let size = fromIntegral (Bytes.length bytes)
      info <- store (publisher.writer.createObject key size (atomicModifyIORef' source ("",)))
      sql $
        write
          """
          UPDATE hanmoto.revision_thumbnails
          SET state = 'ready', failure = NULL, claim_id = NULL, generation = $1->>'generation',
              high_resolution = true, refresh_pending = false,
              digest = $1->>'digest', bytes = ($1->>'bytes')::bigint, rendered_at = clock_timestamp()
          WHERE publication_id = $1->>'publication' AND revision_id = $1->>'revision'
            AND claim_id = $1->>'claim'
          """
          ( Json.toJSON $
              Map.fromList $
                [("generation", generationText info.generation), ("digest", digestText (hashBytes (Lazy.fromStrict bytes))), ("bytes", Text.pack (show size))]
                  <> claimPayload claim
          )
      pure True

failThumbnail :: (Store :> es) => ThumbnailClaim -> Text -> Eff es ()
failThumbnail claim reason =
  runTransaction $
    write
      """
      UPDATE hanmoto.revision_thumbnails
      SET state = CASE WHEN state = 'pending' AND (attempts >= 5 OR $1->>'reason' = 'revision_unavailable')
                       THEN 'failed' ELSE state END,
          refresh_pending = refresh_pending AND attempts < 5 AND $1->>'reason' <> 'revision_unavailable',
          failure = $1->>'reason', claim_id = NULL
      WHERE publication_id = $1->>'publication' AND revision_id = $1->>'revision'
        AND claim_id = $1->>'claim'
      """
      (Json.toJSON (Map.fromList (("reason", reason) : claimPayload claim)))

returnThumbnail :: (Store :> es) => ThumbnailClaim -> Eff es ()
returnThumbnail claim =
  runTransaction $
    write
      """
      UPDATE hanmoto.revision_thumbnails
      SET attempts = attempts - 1, claim_id = NULL, next_attempt_at = clock_timestamp() + interval '30 seconds'
      WHERE publication_id = $1->>'publication' AND revision_id = $1->>'revision'
        AND claim_id = $1->>'claim'
      """
      (Json.toJSON (Map.fromList (claimPayload claim)))

readThumbnail :: (Store :> es) => PublicationId -> RevisionId -> Eff es (Maybe StoredThumbnail)
readThumbnail publication revision =
  runTransaction $
    Tx.statement (Json.toJSON (Map.fromList (thumbnailIdentity publication revision))) $
      statement
        """
        SELECT generation, digest, bytes, high_resolution FROM hanmoto.revision_thumbnails
        WHERE publication_id = $1->>'publication' AND revision_id = $1->>'revision' AND state = 'ready'
        """
        ( Dec.rowMaybe $
            StoredThumbnail
              <$> (Generation <$> Dec.column (Dec.nonNullable Dec.text))
              <*> Dec.column (Dec.nonNullable Dec.text)
              <*> (fromIntegral <$> Dec.column (Dec.nonNullable Dec.int8))
              <*> Dec.column (Dec.nonNullable Dec.bool)
        )

-- The caller holds this publication's lock. A missing object is a completed deletion.
deleteThumbnailObject :: (PublicationEffects es) => Publisher -> ObjectKey -> Publish es ()
deleteThumbnailObject publisher key = do
  found <- liftIO (publisher.reader.inspectObject key)
  case found of
    Left (MissingObject _) -> pure ()
    Left failure -> throwE (StorageFailure failure)
    Right info -> do
      _ <- store (publisher.writer.deleteObject key info.generation)
      pure ()

deleteQueuedThumbnail :: (PublicationEffects es) => Publisher -> PublicationId -> RevisionId -> Publish es ()
deleteQueuedThumbnail publisher publication revision = do
  deleteThumbnailObject publisher (thumbnailKey publication revision)
  deleteThumbnailObject publisher (legacyThumbnailKey publication revision)
  sql $
    write
      """
      DELETE FROM hanmoto.thumbnail_cleanup
      WHERE publication_id = $1->>'publication' AND revision_id = $1->>'revision'
      """
      (Json.toJSON (Map.fromList (thumbnailIdentity publication revision)))

pendingThumbnails :: Maybe PublicationId -> Tx.Transaction [(PublicationId, RevisionId)]
pendingThumbnails publication =
  Tx.statement (Json.toJSON (KindID.toText <$> publication)) $
    statement
      """
      SELECT publication_id, revision_id FROM hanmoto.thumbnail_cleanup
      WHERE $1 = 'null'::jsonb OR publication_id = ($1 #>> '{}')
      ORDER BY publication_id, revision_id
      LIMIT CASE WHEN $1 = 'null'::jsonb THEN 100 ELSE NULL END
      """
      (Dec.rowList ((,) <$> Dec.column (Dec.nonNullable publicationIdColumn) <*> Dec.column (Dec.nonNullable revisionIdColumn)))

drainPublicationThumbnails :: (PublicationEffects es) => Publisher -> PublicationId -> Publish es Int
drainPublicationThumbnails publisher publication = do
  jobs <- sql (pendingThumbnails (Just publication))
  finishThumbnailCleanup [deleteQueuedThumbnail publisher pub rev | (pub, rev) <- jobs]

finishThumbnailCleanup :: [Publish es ()] -> Publish es Int
finishThumbnailCleanup actions = do
  results <- lift (traverse runExceptT actions)
  case sequence results of
    Left failure -> throwE failure
    Right finished -> pure (length finished)

cleanThumbnails ::
  (PublicationEffects es) => Publisher -> Maybe PublicationId -> Eff es (Either PublishFailure Int)
cleanThumbnails publisher selection = runExceptT $ case selection of
  Just publication -> withPublicationLock publisher publication (drainPublicationThumbnails publisher publication)
  Nothing -> do
    jobs <- sql (pendingThumbnails Nothing)
    finishThumbnailCleanup
      [ withPublicationLock publisher publication (deleteQueuedThumbnail publisher publication revision)
      | (publication, revision) <- jobs
      ]
