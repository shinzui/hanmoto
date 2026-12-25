{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Publication.Store
  ( submitPublication,
    submitPublicationWith,
    submitPublicationAudited,
    lookupPublicationReceipt,
    PublicationEffects,
    readPublication,
    AnalyticsPolicy (..),
    readAnalytics,
    setAnalytics,
    recoverAnalyticsConfirmations,
    claimPublicationProvisioning,
    matchesPublicationProvisioning,
    readRevisionMetadata,
    readAssociation,
    resolveRevision,
    RevisionSelector (..),
    rebuildPublicationProjection,
    backfillPublicationActivity,
    publicationKeys,
  )
where

import Control.Monad (forM_, join, unless, void, when)
import Data.Aeson (FromJSON, Value, object, (.=))
import Data.Aeson qualified as Json
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Foldable (find, toList)
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (scanl')
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isNothing)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime, getCurrentTime)
import Effectful (Eff, IOE, liftIO, (:>))
import Effectful.Error.Static (Error)
import Hanmoto.Collection.Activity qualified as CA
import Hanmoto.Collection.Store qualified as Collections
import Hanmoto.Generated.Nominals (labelIdText, parseLabelId)
import Hanmoto.Integration.Events qualified as Integration
import Hanmoto.Publication.Activity qualified as Activity
import Hanmoto.Publication.Association qualified as Association
import Hanmoto.Publication.Catalog qualified as Catalog
import Hanmoto.Publication.EventFields
import Hanmoto.Publication.Generated.Codec (publicationCodec)
import Hanmoto.Publication.Generated.Domain qualified as Domain
import Hanmoto.Publication.Generated.EventStream (publicationCategory, publicationEventStream)
import Hanmoto.Publication.Generated.Transducer (publicationTransducer)
import Hanmoto.Publication.Identity
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Revision
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Keiki.Core qualified as Keiki
import Keiro.Codec (decodeRecorded)
import Keiro.Command qualified as Keiro
import Keiro.Stream (entityStream, streamName)
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Effect.Resource (KirokuStoreResource)
import Kiroku.Store.Error (StoreError)
import Kiroku.Store.HistoryRetention (lockStreamHistoryForReplayTx, readStreamForwardTx)
import Kiroku.Store.Transaction (runTransaction)
import Kiroku.Store.Types (AppendResult (..), StreamVersion (..))
import Kiroku.Store.Types qualified as Kiroku

type PublicationEffects es =
  ( IOE :> es,
    Store :> es,
    KirokuStoreResource :> es,
    Error StoreError :> es
  )

data Snapshot = Snapshot
  { version :: !Int64,
    state :: !(Maybe PublicationState),
    receipt :: !(Maybe (Text, Value)),
    label :: !(Maybe Text),
    association :: !(Maybe ProjectAssociation),
    -- | The publication holding the requested project and slug, if any.
    slugHolder :: !(Maybe Text)
  }

data PendingWrite = PendingWrite
  { command :: !Domain.PublicationCommand,
    result :: !PublicationResult
  }

-- | The caller supplies a publication-specific, authorized actor. The same
-- operation key and intent return the original response even after current moves.
submitPublication ::
  (PublicationEffects es) =>
  PublicationId ->
  CommandActor ->
  OperationKey ->
  PublicationMutation ->
  Eff es (Either PublicationFailure PublicationResult)
submitPublication publication actor key mutation =
  submitPublicationWith publication actor key mutation (const (pure ()))

-- | Include an application-side write in the accepted command transaction.
-- The hook runs for a new event or no-op receipt and is skipped on receipt replay.
submitPublicationWith ::
  (PublicationEffects es) =>
  PublicationId ->
  CommandActor ->
  OperationKey ->
  PublicationMutation ->
  (PublicationResult -> Tx.Transaction ()) ->
  Eff es (Either PublicationFailure PublicationResult)
submitPublicationWith = submitPublicationAudited False

submitPublicationAudited ::
  (PublicationEffects es) =>
  Bool ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  PublicationMutation ->
  (PublicationResult -> Tx.Transaction ()) ->
  Eff es (Either PublicationFailure PublicationResult)
submitPublicationAudited administrative publication actor key mutation onCommit = do
  now <- liftIO getCurrentTime
  labelCandidate <- case mutation of
    SetRevisionLabel {} -> liftIO (KindID.toText <$> KindID.genKindID @"label")
    _ -> pure ""
  attempt now labelCandidate (8 :: Int)
  where
    publicationKey = KindID.toText publication
    target = entityStream publicationCategory publicationKey
    fingerprint = intentFingerprint actor mutation
    request = requestValue publication actor key mutation

    attempt _ _ 0 = pure (Left ConcurrentWrite)
    attempt now labelCandidate remaining = do
      snapshot <- runTransaction (readSnapshot request)
      case snapshot.receipt of
        Just receipt -> pure (replayReceipt fingerprint receipt)
        Nothing -> case decide actor now labelCandidate snapshot mutation of
          Left rejected -> pure (Left rejected)
          Right (Left noChange) -> do
            outcome <- runTransaction $ do
              current <- lockAndRead publicationKey request
              if current.version /= snapshot.version
                then pure Nothing
                else case current.receipt of
                  Just receipt -> pure (Just (replayReceipt fingerprint receipt))
                  Nothing -> do
                    onCommit noChange
                    writeReceipt publicationKey actor key fingerprint noChange
                    pure (Just (Right noChange))
            maybe (attempt now labelCandidate (remaining - 1)) pure outcome
          Right (Right pending) -> do
            committed <-
              Keiro.runCommandWithSqlEventsControlled
                Keiro.defaultRunCommandOptions
                publicationEventStream
                target
                pending.command
                (persist snapshot pending)
            case committed of
              Right (Keiro.SqlCommandCommitted _ result) -> pure (fromMaybe (Left PublicationStreamFailure) result)
              Right (Keiro.SqlCommandRolledBack outcome) ->
                maybe (attempt now labelCandidate (remaining - 1)) pure outcome
              Right (Keiro.SqlCommandNoOp _) -> pure (Left PublicationStreamFailure)
              Left _ -> do
                current <- runTransaction (readSnapshot request)
                if current.version == snapshot.version && isNothing current.receipt
                  then pure (Left PublicationStreamFailure)
                  else attempt now labelCandidate (remaining - 1)

    persist snapshot pending events appended = do
      latest <- lockAndRead publicationKey request
      let StreamVersion committedVersion = appended.streamVersion
      case latest.receipt of
        Just receipt -> pure (Keiro.RollbackSqlTransaction (Just (replayReceipt fingerprint receipt)))
        Nothing
          | snapshot.version /= latest.version || committedVersion /= latest.version + 1 ->
              pure (Keiro.RollbackSqlTransaction Nothing)
          | [(event, recorded)] <- events,
            Just projection <- projectEvent latest.state event -> do
              before <- Association.readAssociationTx publicationKey
              claimed <- claimAssociation publicationKey mutation event
              if not claimed
                then pure (Keiro.RollbackSqlTransaction (Just (Left SlugTaken)))
                else do
                  mapM_ (Integration.appendFactTx (Integration.publicationFactIdentity recorded)) (Integration.publicationFact publicationKey actor mutation before event projection)
                  commitEvent committedVersion event projection (Association.associationChanges before mutation event latest.state projection)
          | otherwise ->
              pure (Keiro.RollbackSqlTransaction (Just (Left PublicationStreamFailure)))
      where
        commitEvent committedVersion event projection indexed = do
          writeProjection publicationKey committedVersion projection
          writePrivateData publication actor projection.lastChangedAt administrative mutation event
          let activity = Activity.eventActivity publicationKey committedVersion (Just mutation) projection event
          void (Activity.recordActivity activity {Activity.administrative = administrative})
          Catalog.writeCatalog publicationKey
          updateRevisionCatalog publicationKey event projection
          advanceReferences publicationKey event
          Association.recordAssociationChanges publicationKey projection.lastChangedAt indexed
          onCommit pending.result
          writeReceipt publicationKey actor key fingerprint pending.result
          pure (Keiro.CommitSqlTransaction (Just (Right pending.result)))

lookupPublicationReceipt ::
  (Store :> es) =>
  PublicationId ->
  CommandActor ->
  OperationKey ->
  PublicationMutation ->
  Eff es (Maybe (Either PublicationFailure PublicationResult))
lookupPublicationReceipt publication actor key mutation = do
  snapshot <- runTransaction (readSnapshot (requestValue publication actor key mutation))
  pure (replayReceipt (intentFingerprint actor mutation) <$> snapshot.receipt)

requestValue :: PublicationId -> CommandActor -> OperationKey -> PublicationMutation -> Value
requestValue publication actor key mutation =
  object
    [ "publication" .= KindID.toText publication,
      "actor" .= actor.principal,
      "operation" .= operationKeyText key,
      "label" .= label,
      "project" .= fmap (.project) requested,
      "slug" .= fmap (.slug) requested
    ]
  where
    label = case mutation of
      SetRevisionLabel name _ -> name
      _ -> ""
    requested = case mutation of
      AssociateProject _ association -> Just association
      _ -> Nothing

replayReceipt :: (FromJSON a) => Text -> (Text, Value) -> Either PublicationFailure a
replayReceipt fingerprint (previous, result)
  | fingerprint /= previous = Left OperationKeyConflict
  | otherwise = case Json.fromJSON result of
      Json.Success decoded -> Right decoded
      Json.Error _ -> Left PublicationStreamFailure

intentFingerprint :: CommandActor -> PublicationMutation -> Text
intentFingerprint actor mutation =
  digestText $ hashBytes $ Json.encode (actor, intent)
  where
    intent = case mutation of
      CreatePublication owner details -> verb "create" (owner, details)
      RetitlePublication details -> verb "retitle" details
      TransferPublicationOwner owner -> verb "transfer-owner" owner
      PublishRevision verified notes expected setCurrent ->
        verb "publish" (digestText (manifestDigest verified.manifest), notes, expected, setCurrent)
      SetCurrentRevision revision expected -> verb "set-current" (revision, expected)
      SetRevisionLabel label revision -> verb "label" (label, revision)
      WithdrawRevision revision reason replacement -> verb "withdraw" (revision, reason, replacement)
      ArchivePublication -> verb "archive" ()
      RestorePublication -> verb "restore" ()
      ErasePublication -> verb "erase" ()
      -- The authorized prior association is a precondition, not intent, so
      -- a retry after success replays the same receipt.
      AssociateProject _ association -> verb "associate" association
      DissociateProject _ -> verb "dissociate" ()
    verb name details = object ["command" .= (name :: Text), "details" .= details]

decide ::
  CommandActor ->
  UTCTime ->
  Text ->
  Snapshot ->
  PublicationMutation ->
  Either PublicationFailure (Either PublicationResult PendingWrite)
decide actor now newLabel snapshot mutation = case (snapshot.state, mutation) of
  (Nothing, CreatePublication owner details)
    | validTitle details -> accept (Domain.Create (Domain.CreateData owner actor.principal now)) emptyResult
    | otherwise -> Left InvalidMetadata
  (Nothing, _) -> Left PublicationMissing
  (Just state, _) | state.status == Erased -> Left (InvalidLifecycle Erased)
  (Just _, CreatePublication {}) -> Left PublicationAlreadyExists
  (Just state, _) -> decideExisting state
  where
    accept command result = Right (Right (PendingWrite command result))
    unchanged result = Right (Left result {changed = False})
    emptyResult = PublicationResult Nothing Nothing Nothing True

    decideExisting state =
      let result = emptyResult {resultCurrent = state.current}
          active = unless (state.status == Active) (Left (InvalidLifecycle state.status))
          archived = unless (state.status == Archived) (Left (InvalidLifecycle state.status))
          requireRevision revision =
            case lookupRevision state revision of
              Just record | isNothing record.withdrawnAt -> Right record
              _ -> Left (InvalidRevision revision)
          revisionResult record =
            result {resultRevision = Just record.revisionId, resultSequence = Just record.sequence}
       in case mutation of
            CreatePublication {} -> Left PublicationAlreadyExists
            RetitlePublication details -> do
              unless (validTitle details) (Left InvalidMetadata)
              accept (Domain.Retitle (Domain.RetitleData actor.principal now)) result
            TransferPublicationOwner owner
              | state.owner == Just owner -> unchanged result
              | otherwise -> accept (Domain.TransferOwner (Domain.TransferOwnerData owner actor.principal now)) result
            PublishRevision verified _ expected setCurrent -> do
              active
              checkExpected expected state
              let digest = digestText (manifestDigest verified.manifest)
              case state.current >>= lookupRevision state of
                Just current | current.digest == digest -> unchanged (revisionResult current)
                _ -> do
                  unless (isNothing (lookupRevision state verified.revisionId)) (Left (RevisionAlreadyExists verified.revisionId))
                  unless (state.lastSequence < maxBound) (Left SequenceExhausted)
                  let next = state.lastSequence + 1
                      newCurrent = if setCurrent then Just verified.revisionId else state.current
                      blobs = Set.toAscList (Set.fromList (map (digestText . (.sha256Digest)) (manifestFiles verified.manifest)))
                      command =
                        Domain.CommitRevision $
                          Domain.CommitRevisionData
                            verified.revisionId
                            (fromIntegral next)
                            digest
                            (BlobDigests blobs)
                            setCurrent
                            actor.principal
                            (AgentSession actor.agentSession)
                            now
                  accept command (PublicationResult (Just verified.revisionId) (Just next) newCurrent True)
            SetCurrentRevision revision expected -> do
              active
              checkExpected expected state
              record <- requireRevision revision
              let updated = (revisionResult record) {resultCurrent = Just revision}
              if state.current == Just revision
                then unchanged updated
                else accept (Domain.SetCurrent (Domain.SetCurrentData revision actor.principal now)) updated
            SetRevisionLabel label revision -> do
              active
              unless (not (Text.null (Text.strip label)) && Text.length label <= 256) (Left InvalidMetadata)
              record <- requireRevision revision
              identifier <- either (const (Left PublicationStreamFailure)) Right (parseLabelId (fromMaybe newLabel snapshot.label))
              accept (Domain.SetLabel (Domain.SetLabelData identifier revision actor.principal now)) (revisionResult record)
            WithdrawRevision revision reason replacement -> do
              unless (not (Text.null (Text.strip reason))) (Left InvalidMetadata)
              record <- requireRevision revision
              forM_ replacement $ \target -> do
                unless (target /= revision && state.current == Just revision) (Left InvalidReplacement)
                _ <- requireRevision target
                pure ()
              let newCurrent = if state.current == Just revision then replacement else state.current
              accept
                (Domain.Withdraw (Domain.WithdrawData revision (ReplacementRevision replacement) actor.principal now))
                ((revisionResult record) {resultCurrent = newCurrent})
            ArchivePublication -> active >> accept (Domain.Archive (Domain.ArchiveData actor.principal now)) result
            RestorePublication -> archived >> accept (Domain.Restore (Domain.RestoreData actor.principal now)) result
            ErasePublication -> accept (Domain.Erase (Domain.EraseData actor.principal now)) emptyResult
            AssociateProject expected requested
              | snapshot.association == Just requested -> unchanged result
              | otherwise -> do
                  active
                  unless (snapshot.association == expected) (Left (AssociationChanged snapshot.association))
                  unless (isNothing snapshot.slugHolder) (Left SlugTaken)
                  accept (Domain.Associate (Domain.AssociateData actor.principal now)) result
            DissociateProject expected
              | isNothing snapshot.association -> unchanged result
              | otherwise -> do
                  unless (snapshot.association == expected) (Left (AssociationChanged snapshot.association))
                  accept (Domain.Dissociate (Domain.DissociateData actor.principal now)) result

    validTitle details = not (Text.null (Text.strip details.title))

checkExpected :: ExpectedCurrent -> PublicationState -> Either PublicationFailure ()
checkExpected expected state = case expected of
  AnyCurrent -> Right ()
  ExpectCurrent current
    | current == state.current -> Right ()
    | otherwise -> Left (CurrentConflict state.current)

readSnapshot :: Value -> Tx.Transaction Snapshot
readSnapshot request =
  Tx.statement request $
    jsonStatement
      """
      SELECT coalesce(h.stream_version, 0), h.state, r.intent_digest, r.result, l.label_id,
             a.project, a.slug, holder.publication_id
      FROM jsonb_to_record($1) AS request(publication text, actor text, operation text, label text, project text, slug text)
      LEFT JOIN hanmoto.publication_state h ON h.publication_id = request.publication
      LEFT JOIN hanmoto.publication_receipts r
        ON (r.publication_id, r.actor, r.operation_key) = (request.publication, request.actor, request.operation)
      LEFT JOIN hanmoto.label_names l ON (l.publication_id, l.label_name) = (request.publication, request.label)
      LEFT JOIN hanmoto.publication_associations a ON a.publication_id = request.publication
      LEFT JOIN hanmoto.publication_associations holder ON (holder.project, holder.slug) = (request.project, request.slug)
      """
      ( Dec.singleRow $
          Snapshot
            <$> Dec.column (Dec.nonNullable Dec.int8)
            <*> nullableJsonColumn
            <*> ((\digest result -> (,) <$> digest <*> result) <$> Dec.column (Dec.nullable Dec.text) <*> nullableJsonColumn)
            <*> Dec.column (Dec.nullable Dec.text)
            <*> (liftA2 ProjectAssociation <$> Dec.column (Dec.nullable Dec.text) <*> Dec.column (Dec.nullable Dec.text))
            <*> Dec.column (Dec.nullable Dec.text)
      )

-- | Claim the requested slug inside the event transaction. The primary key
-- decides a race: a concurrent claim waits, then finds the slug taken.
claimAssociation :: Text -> PublicationMutation -> Domain.PublicationEvent -> Tx.Transaction Bool
claimAssociation publication mutation event = case (mutation, event) of
  (AssociateProject _ requested, Domain.PublicationAssociated fields) -> do
    deletePublicationRows publication "DELETE FROM hanmoto.publication_associations WHERE publication_id = $1"
    claimed <-
      Tx.statement
        (object ["publication" .= publication, "project" .= requested.project, "slug" .= requested.slug, "at" .= fields.timestamp])
        $ jsonStatement
          """
          INSERT INTO hanmoto.publication_associations (project, slug, publication_id, associated_at)
          SELECT project, slug, publication, at
          FROM jsonb_to_record($1) AS request(project text, slug text, publication text, at timestamptz)
          ON CONFLICT (project, slug) DO NOTHING
          RETURNING true
          """
          (Dec.rowMaybe (Dec.column (Dec.nonNullable Dec.bool)))
    pure (claimed == Just True)
  (DissociateProject _, Domain.PublicationDissociated _) -> do
    deletePublicationRows publication "DELETE FROM hanmoto.publication_associations WHERE publication_id = $1"
    pure True
  _ -> pure True

lockAndRead :: Text -> Value -> Tx.Transaction Snapshot
lockAndRead publication request = lockPublication publication >> readSnapshot request

lockPublication :: Text -> Tx.Transaction ()
lockPublication publication =
  Tx.statement publication $
    textStatement
      "SELECT 1 FROM hanmoto.publication_state WHERE publication_id = $1 FOR UPDATE"
      Dec.noResult

writeProjection :: Text -> Int64 -> PublicationState -> Tx.Transaction ()
writeProjection publication version state =
  writeJson
    """
    INSERT INTO hanmoto.publication_state (publication_id, stream_version, state)
    SELECT publication, version, state FROM jsonb_to_record($1) AS new(publication text, version bigint, state jsonb)
    ON CONFLICT (publication_id) DO UPDATE SET stream_version = excluded.stream_version, state = excluded.state
    """
    (object ["publication" .= publication, "version" .= version, "state" .= state])

updateRevisionCatalog :: Text -> Domain.PublicationEvent -> PublicationState -> Tx.Transaction ()
updateRevisionCatalog publication event state = case event of
  Domain.RevisionPublished fields -> upsert fields.revisionId
  Domain.RevisionWithdrawn fields -> upsert fields.revisionId
  Domain.PublicationErased _ -> Catalog.removeRevisions publication
  _ -> pure ()
  where
    upsert revision = mapM_ (Catalog.writeRevision publication) (Map.lookup (revisionIdText revision) state.revisions)

writeReceipt :: (Json.ToJSON a) => Text -> CommandActor -> OperationKey -> Text -> a -> Tx.Transaction ()
writeReceipt publication actor key fingerprint result =
  writeJson
    """
    INSERT INTO hanmoto.publication_receipts (publication_id, actor, operation_key, intent_digest, result)
    SELECT publication, actor, operation, fingerprint, result
    FROM jsonb_to_record($1) AS receipt(publication text, actor text, operation text, fingerprint text, result jsonb)
    """
    (object ["publication" .= publication, "actor" .= actor.principal, "operation" .= operationKeyText key, "fingerprint" .= fingerprint, "result" .= result])

writePrivateData :: PublicationId -> CommandActor -> UTCTime -> Bool -> PublicationMutation -> Domain.PublicationEvent -> Tx.Transaction ()
writePrivateData pub author instant administrative mutation event = case mutation of
  CreatePublication _ details -> upsertMetadata details
  RetitlePublication details -> upsertMetadata details
  PublishRevision verified notes _ _ ->
    writeJson
      """
      INSERT INTO hanmoto.revision_metadata (publication_id, revision_id, details)
      SELECT publication, revision, notes FROM jsonb_to_record($1) AS metadata(publication text, revision text, notes jsonb)
      """
      (object ["publication" .= publication, "revision" .= revisionIdText verified.revisionId, "notes" .= notes])
  SetRevisionLabel name _
    | Domain.RevisionLabelled fields <- event ->
        writeJson
          """
          INSERT INTO hanmoto.label_names (publication_id, label_name, label_id)
          SELECT publication, name, identifier FROM jsonb_to_record($1) AS label(publication text, name text, identifier text)
          ON CONFLICT (publication_id, label_name) DO NOTHING
          """
          (object ["publication" .= publication, "name" .= name, "identifier" .= labelIdText fields.labelId])
  WithdrawRevision revision reason _ ->
    writeJson
      """
      UPDATE hanmoto.revision_metadata AS m SET withdrawal_reason = request.reason
      FROM jsonb_to_record($1) AS request(publication text, revision text, reason text)
      WHERE (m.publication_id, m.revision_id) = (request.publication, request.revision)
      """
      (object ["publication" .= publication, "revision" .= revisionIdText revision, "reason" .= reason])
  ErasePublication -> do
    previous <- Collections.deleteMembership pub
    forM_ previous $ \c -> do
      writeJson "INSERT INTO hanmoto.collection_link_cleanup (publication_id,collection_id) VALUES ($1->>'publication',$1->>'collection')" (object ["publication" .= pub, "collection" .= c])
      void $ CA.recordCollectionActivity (CA.CollectionActivityRecord c ("member:" <> publication <> ":erased") instant CA.CollectionPublicationRemoved author.principal author.agentSession administrative (object ["publication" .= pub]))
    Activity.eraseActivity publication
    deletePublicationRows publication "DELETE FROM hanmoto.publication_analytics WHERE publication_id = $1"
    deletePublicationRows publication "DELETE FROM hanmoto.publication_metadata WHERE publication_id = $1"
    deletePublicationRows publication "DELETE FROM hanmoto.revision_metadata WHERE publication_id = $1"
    deletePublicationRows publication "DELETE FROM hanmoto.label_names WHERE publication_id = $1"
    deletePublicationRows publication "DELETE FROM hanmoto.publication_associations WHERE publication_id = $1"
    deletePublicationRows publication "DELETE FROM hanmoto.publication_receipts WHERE publication_id = $1"
    deletePublicationRows publication "DELETE FROM hanmoto.publication_provisioning WHERE publication_id = $1"
    deletePublicationRows publication "DELETE FROM hanmoto.publication_role_intents WHERE publication_id = $1"
    deletePublicationRows publication "UPDATE hanmoto.share_links SET status = 'revoked', token_digest = NULL, note = NULL, revoked_at = COALESCE(revoked_at, now()) WHERE publication_id = $1"
  _ -> pure ()
  where
    publication = KindID.toText pub
    upsertMetadata details =
      writeJson
        """
        INSERT INTO hanmoto.publication_metadata (publication_id, details)
        SELECT publication, details FROM jsonb_to_record($1) AS metadata(publication text, details jsonb)
        ON CONFLICT (publication_id) DO UPDATE SET details = excluded.details
        """
        (object ["publication" .= publication, "details" .= details])

advanceReferences :: Text -> Domain.PublicationEvent -> Tx.Transaction ()
advanceReferences publication = \case
  Domain.RevisionPublished fields ->
    let BlobDigests digests = fields.blobDigests
     in insertReferences publication fields.revisionId digests
  Domain.RevisionWithdrawn fields ->
    writeJson
      """
      DELETE FROM hanmoto.blob_references AS r
      USING jsonb_to_record($1) AS command(publication text, revision text)
      WHERE (r.publication_id, r.revision_id) = (command.publication, command.revision)
      """
      (object ["publication" .= publication, "revision" .= revisionIdText fields.revisionId])
  Domain.PublicationErased _ ->
    deletePublicationRows publication "DELETE FROM hanmoto.blob_references WHERE publication_id = $1"
  _ -> pure ()

insertReferences :: Text -> RevisionId -> [Text] -> Tx.Transaction ()
insertReferences publication revision digests =
  writeJson
    """
    INSERT INTO hanmoto.blob_references (publication_id, revision_id, digest)
    SELECT publication, revision, item.digest FROM
    jsonb_to_record($1) AS command(publication text, revision text, digests jsonb)
    CROSS JOIN LATERAL jsonb_array_elements_text(command.digests) AS item(digest)
    """
    (object ["publication" .= publication, "revision" .= revisionIdText revision, "digests" .= digests])

-- | Replace the rebuildable projections from one full, locked stream. Private
-- metadata has its own lifetime and is never reconstructed from historical events.
rebuildPublicationProjection :: (Store :> es) => PublicationId -> Eff es (Either PublicationFailure PublicationState)
rebuildPublicationProjection publication =
  withPublicationReplay publication $ \version state _ -> do
    writeProjection publicationKey version state
    Catalog.writeCatalog publicationKey
    Catalog.removeRevisions publicationKey
    mapM_ (Catalog.writeRevision publicationKey) state.revisions
    deletePublicationRows publicationKey "DELETE FROM hanmoto.blob_references WHERE publication_id = $1"
    forM_ (Map.elems state.revisions) $ \revision ->
      when (isNothing revision.withdrawnAt) (insertReferences publicationKey revision.revisionId revision.blobs)
    pure (Right state)
  where
    publicationKey = KindID.toText publication

withPublicationReplay ::
  (Store :> es) =>
  PublicationId ->
  (Int64 -> PublicationState -> [Domain.PublicationEvent] -> Tx.Transaction (Either PublicationFailure a)) ->
  Eff es (Either PublicationFailure a)
withPublicationReplay publication use = runTransaction $ do
  locked <- lockStreamHistoryForReplayTx stream
  case locked of
    Left _ -> pure (Left PublicationMissing)
    Right info
      | isNothing info.deletedAt && info.truncateBefore <= StreamVersion 1 -> do
          history <- readHistory (StreamVersion 0) info.version []
          case history >>= replay info of
            Left problem -> pure (Left problem)
            Right (state, events) -> do
              let StreamVersion version = info.version
              use version state events
    Right _ -> pure (Left PublicationStreamFailure)
  where
    publicationKey = KindID.toText publication
    stream = streamName (entityStream publicationCategory publicationKey)

    readHistory cursor limit pages
      | cursor == limit = pure (Right (concat (reverse pages)))
      | otherwise = do
          page <- toList <$> readStreamForwardTx stream cursor 1_000
          case reverse page of
            [] -> pure (Left PublicationStreamFailure)
            lastEvent : _
              | lastEvent.streamVersion > limit -> pure (Left PublicationStreamFailure)
              | otherwise -> readHistory lastEvent.streamVersion limit (page : pages)

    replay info recorded = do
      let StreamVersion end = info.version
          expected = map StreamVersion [1 .. end]
      unless (map (.streamVersion) recorded == expected && all (belongsTo info) recorded) (Left PublicationStreamFailure)
      events <- either (const (Left PublicationStreamFailure)) Right (traverse (decodeRecorded publicationCodec) recorded)
      case Keiki.applyEventsDetailedEither publicationTransducer (Domain.PublicationAbsent, Domain.initialPublicationRegs) events of
        Left _ -> Left PublicationStreamFailure
        Right _ -> maybe (Left PublicationStreamFailure) (\state -> Right (state, events)) (foldl' projectEvent Nothing events)

    belongsTo info event =
      event.originalStreamId == info.id && event.originalVersion == event.streamVersion

backfillPublicationActivity :: (Store :> es) => PublicationId -> Eff es (Either PublicationFailure Int64)
backfillPublicationActivity publication =
  withPublicationReplay publication $ \_ final events ->
    case traverse sequenceRow (zip3 [1 ..] events (drop 1 (scanl' projectEvent Nothing events))) of
      Nothing -> pure (Left PublicationStreamFailure)
      Just rows
        | final.status == Erased -> do
            inserted <- traverse insert [row | row@(_, _, Domain.PublicationErased _) <- rows]
            pure (Right (count inserted))
        | otherwise -> do
            inserted <- traverse insert rows
            related <- Activity.backfillRelatedActivity publicationKey
            pure (Right (count inserted + related))
  where
    publicationKey = KindID.toText publication
    sequenceRow (version, event, state) = (version,,event) <$> state
    count = fromIntegral . length . filter id
    insert (version, state, event) = do
      let row = Activity.eventActivity publicationKey version Nothing state event
      details <- case event of
        Domain.RevisionLabelled fields ->
          enrich "label" (labelIdText fields.labelId) "SELECT label_name FROM hanmoto.label_names WHERE publication_id = $1->>'publication' AND label_id = $1->>'identifier'" row.details
        Domain.RevisionWithdrawn fields ->
          enrich "reason" (revisionIdText fields.revisionId) "SELECT withdrawal_reason FROM hanmoto.revision_metadata WHERE publication_id = $1->>'publication' AND revision_id = $1->>'identifier'" row.details
        _ -> pure row.details
      Activity.recordActivity row {Activity.details = details}
    enrich key identifier sql details = do
      value <-
        Tx.statement (object ["publication" .= publicationKey, "identifier" .= identifier]) $
          jsonStatement sql (Dec.rowMaybe (Dec.column (Dec.nullable Dec.text)))
      pure $ case (join value, details) of
        (Just text, Json.Object values) -> Json.Object (KeyMap.insert key (Json.String text) values)
        _ -> details

publicationKeys :: (Store :> es) => Eff es [Text]
publicationKeys =
  runTransaction $
    Tx.statement () $
      preparable
        "SELECT publication_id FROM hanmoto.publication_state ORDER BY publication_id"
        Enc.noParams
        (Dec.rowList (Dec.column (Dec.nonNullable Dec.text)))

data AnalyticsPolicy = AnalyticsPolicy
  { enabled :: !Bool,
    -- Nothing means there has never been a transition. Zero denies delivery
    -- until an enable is confirmed or the database clock passes that time.
    enabledForMicros :: !(Maybe Int64)
  }

readAnalytics :: (Store :> es) => PublicationId -> Eff es (Maybe AnalyticsPolicy)
readAnalytics publication = runTransaction (readAnalyticsTx (KindID.toText publication))

readAnalyticsTx :: Text -> Tx.Transaction (Maybe AnalyticsPolicy)
readAnalyticsTx publication =
  Tx.statement publication $
    textStatement
      """
      SELECT COALESCE(analytics.enabled, true),
             CASE WHEN analytics.publication_id IS NOT NULL THEN
               GREATEST(0, floor(EXTRACT(epoch FROM statement_timestamp() - enabled_confirmed_at) * 1000000))::bigint
             END
      FROM hanmoto.publication_state AS state
      LEFT JOIN hanmoto.publication_analytics AS analytics USING (publication_id)
      WHERE state.publication_id = $1 AND state.state->>'status' <> 'Erased'
      """
      (Dec.rowMaybe (AnalyticsPolicy <$> Dec.column (Dec.nonNullable Dec.bool) <*> Dec.column (Dec.nullable Dec.int8)))

setAnalytics ::
  (Store :> es) =>
  Bool ->
  PublicationId ->
  CommandActor ->
  OperationKey ->
  Bool ->
  Eff es (Either PublicationFailure Bool)
setAnalytics administrative publication actor key enabled = do
  recorded <- runTransaction $ do
    lockPublication publicationKey
    policy <- readAnalyticsTx publicationKey
    case policy of
      Nothing -> pure (Left PublicationMissing)
      Just current -> do
        snapshot <- readSnapshot request
        case snapshot.receipt of
          Just receipt -> pure (replayReceipt fingerprint receipt)
          Nothing -> do
            when (current.enabled /= enabled) $ do
              changedAt <- writePreference
              void $
                Activity.recordActivity $
                  Activity.ActivityRecord
                    publicationKey
                    source
                    changedAt
                    Activity.AnalyticsChanged
                    actor.principal
                    actor.agentSession
                    Nothing
                    Nothing
                    administrative
                    (object ["analyticsEnabled" .= enabled])
            writeReceipt publicationKey actor key fingerprint enabled
            pure (Right enabled)
  -- A separate transaction can see the change only after it committed.
  forM_ recorded $ \_ -> runTransaction (confirmAnalytics publicationKey)
  pure recorded
  where
    publicationKey = KindID.toText publication
    fingerprint = digestText (hashBytes (Json.encode (actor, ("set-analytics" :: Text, enabled))))
    -- An encoded pair gives unambiguous boundaries even when keys contain colons.
    source = "analytics:" <> digestText (hashBytes (Json.encode (actor.principal, operationKeyText key)))
    request = object ["publication" .= publicationKey, "actor" .= actor.principal, "operation" .= operationKeyText key]
    writePreference =
      Tx.statement (object ["publication" .= publicationKey, "enabled" .= enabled]) $
        jsonStatement
          """
          INSERT INTO hanmoto.publication_analytics (publication_id, enabled, changed_at)
          SELECT publication, enabled, clock_timestamp()
          FROM jsonb_to_record($1) AS request(publication text, enabled boolean)
          ON CONFLICT (publication_id) DO UPDATE
          SET enabled = excluded.enabled, changed_at = excluded.changed_at, enabled_confirmed_at = NULL
          RETURNING changed_at
          """
          (Dec.singleRow (Dec.column (Dec.nonNullable Dec.timestamptz)))

-- All policy writers lock the publication row before updating its preference.
-- This also lets a different management replica recover a committed transition.
confirmAnalytics :: Text -> Tx.Transaction ()
confirmAnalytics publication = do
  lockPublication publication
  Tx.statement publication $
    textStatement
      """
      UPDATE hanmoto.publication_analytics
      SET enabled_confirmed_at = clock_timestamp()
      WHERE publication_id = $1 AND enabled AND enabled_confirmed_at IS NULL
      """
      Dec.noResult

recoverAnalyticsConfirmations :: (Store :> es) => Eff es ()
recoverAnalyticsConfirmations = do
  pending <-
    runTransaction $
      Tx.statement () $
        preparable
          """
          SELECT publication_id FROM hanmoto.publication_analytics
          WHERE enabled AND enabled_confirmed_at IS NULL
          """
          Enc.noParams
          (Dec.rowList (Dec.column (Dec.nonNullable Dec.text)))
  forM_ pending (runTransaction . confirmAnalytics)

readPublication :: (Store :> es) => PublicationId -> Eff es (Maybe (PublicationState, Maybe PublicationMetadata))
readPublication publication =
  runTransaction $
    Tx.statement (KindID.toText publication) $
      textStatement
        """
        SELECT h.state, m.details FROM hanmoto.publication_state h
        LEFT JOIN hanmoto.publication_metadata m USING (publication_id)
        WHERE h.publication_id = $1
        """
        (Dec.rowMaybe ((,) <$> jsonColumn <*> nullableJsonColumn))

-- | Reserve a publication for a single create intent before writing En tuples.
-- The public projection is committed only after the relationship write succeeds.
claimPublicationProvisioning ::
  (Store :> es) => PublicationId -> CommandActor -> OperationKey -> Text -> PublicationMetadata -> Maybe CollectionId -> Eff es Bool
claimPublicationProvisioning publication actor key owner details collection =
  runTransaction
    $ Tx.statement
      (object ["publication" .= KindID.toText publication, "fingerprint" .= fingerprint])
    $ jsonStatement
      """
      INSERT INTO hanmoto.publication_provisioning AS existing (publication_id, intent_fingerprint)
      SELECT publication, fingerprint FROM jsonb_to_record($1) AS request(publication text, fingerprint text)
      ON CONFLICT (publication_id) DO UPDATE SET intent_fingerprint = existing.intent_fingerprint
      RETURNING existing.intent_fingerprint = ($1->>'fingerprint')
      """
      (Dec.singleRow (Dec.column (Dec.nonNullable Dec.bool)))
  where
    fingerprint = provisioningFingerprint actor key owner details collection

matchesPublicationProvisioning :: (Store :> es) => PublicationId -> CommandActor -> OperationKey -> Text -> PublicationMetadata -> Maybe CollectionId -> Eff es (Maybe Bool)
matchesPublicationProvisioning publication actor key owner details collection =
  runTransaction $
    Tx.statement (object ["publication" .= publication, "fingerprint" .= provisioningFingerprint actor key owner details collection]) $
      jsonStatement "SELECT intent_fingerprint=($1->>'fingerprint') FROM hanmoto.publication_provisioning WHERE publication_id=$1->>'publication'" (Dec.rowMaybe (Dec.column (Dec.nonNullable Dec.bool)))

provisioningFingerprint :: CommandActor -> OperationKey -> Text -> PublicationMetadata -> Maybe CollectionId -> Text
provisioningFingerprint actor key owner details collection =
  let original = (operationKeyText key, intentFingerprint actor (CreatePublication owner details))
   in digestText $ hashBytes $ case collection of
        Nothing -> Json.encode original
        Just c -> Json.encode (original, c)

readRevisionMetadata ::
  (Store :> es) => PublicationId -> RevisionId -> Eff es (Maybe (RevisionMetadata, Maybe Text))
readRevisionMetadata publication revision =
  runTransaction $
    Tx.statement (object ["publication" .= KindID.toText publication, "revision" .= revisionIdText revision]) $
      jsonStatement
        """
        SELECT m.details, m.withdrawal_reason
        FROM hanmoto.revision_metadata m
        CROSS JOIN jsonb_to_record($1) AS request(publication text, revision text)
        WHERE (m.publication_id, m.revision_id) = (request.publication, request.revision)
        """
        (Dec.rowMaybe ((,) <$> jsonColumn <*> Dec.column (Dec.nullable Dec.text)))

readAssociation :: (Store :> es) => PublicationId -> Eff es (Maybe ProjectAssociation)
readAssociation publication =
  runTransaction $
    Tx.statement (KindID.toText publication) $
      textStatement
        "SELECT project, slug FROM hanmoto.publication_associations WHERE publication_id = $1"
        (Dec.rowMaybe (ProjectAssociation <$> Dec.column (Dec.nonNullable Dec.text) <*> Dec.column (Dec.nonNullable Dec.text)))

data RevisionSelector = Current | ById !RevisionId | BySequence !RevisionSequence | ByLabel !Text
  deriving stock (Eq, Show)

resolveRevision :: (Store :> es) => PublicationId -> RevisionSelector -> Eff es (Maybe RevisionRecord)
resolveRevision publication selector =
  runTransaction $ do
    result <-
      Tx.statement (object ["publication" .= KindID.toText publication, "label" .= label]) $
        jsonStatement
          """
          SELECT h.state, l.label_id FROM hanmoto.publication_state h
          CROSS JOIN jsonb_to_record($1) AS request(publication text, label text)
          LEFT JOIN hanmoto.label_names l ON (h.publication_id, request.label) = (l.publication_id, l.label_name)
          WHERE h.publication_id = request.publication
          """
          (Dec.rowMaybe ((,) <$> jsonColumn <*> Dec.column (Dec.nullable Dec.text)))
    pure $ do
      (state, labelIdentifier) <- result
      case selector of
        Current -> state.current >>= lookupRevision state
        ById revision -> lookupRevision state revision
        BySequence number -> find ((== sequenceNumber number) . (.sequence)) (Map.elems state.revisions)
        ByLabel _ -> labelIdentifier >>= flip Map.lookup state.labels >>= lookupRevision state
  where
    label = case selector of
      ByLabel name -> name
      _ -> ""

deletePublicationRows :: Text -> Text -> Tx.Transaction ()
deletePublicationRows publication sql = Tx.statement publication (textStatement sql Dec.noResult)

writeJson :: Text -> Value -> Tx.Transaction ()
writeJson sql value = Tx.statement value (jsonStatement sql Dec.noResult)

textStatement :: Text -> Dec.Result a -> Statement Text a
textStatement sql = preparable sql (Enc.param (Enc.nonNullable Enc.text))

jsonStatement :: Text -> Dec.Result a -> Statement Value a
jsonStatement sql = preparable sql (Enc.param (Enc.nonNullable Enc.jsonb))

jsonColumn :: (FromJSON a) => Dec.Row a
jsonColumn = Dec.column (Dec.nonNullable jsonValue)

nullableJsonColumn :: (FromJSON a) => Dec.Row (Maybe a)
nullableJsonColumn = Dec.column (Dec.nullable jsonValue)

jsonValue :: (FromJSON a) => Dec.Value a
jsonValue = Dec.refine parse Dec.jsonb
  where
    parse value = case Json.fromJSON value of
      Json.Success decoded -> Right decoded
      Json.Error message -> Left (Text.pack message)
