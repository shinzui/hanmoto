{-# LANGUAGE MultilineStrings #-}

-- | The association facts Mori indexes, as an append-only change record, and
-- resolution of a project slug to a concrete revision.
--
-- Each change holds identity facts only: the publication, its project and slug,
-- the association state, its lifecycle and its current revision. Titles,
-- descriptions, owners and shares never enter the record.
module Hanmoto.Publication.Association
  ( AssociationState (..),
    AssociationChange (..),
    ChangeRow (..),
    Resolution (..),
    readAssociationTx,
    associationChanges,
    recordAssociationChanges,
    readChangePage,
    readAssociated,
    selectRevision,
    lifecycleText,
  )
where

import Data.Aeson (object, (.=))
import Data.Aeson qualified as Json
import Data.Foldable (find)
import Data.Int (Int64)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hanmoto.Publication.Generated.Domain qualified as Domain
import Hanmoto.Publication.Identity (RevisionId, revisionIdText)
import Hanmoto.Publication.Revision
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Hasql (KeyColumn (..), SortDirection (..), SortSpec (..), int8Key, paginate)

data AssociationState = AssociatedState | DissociatedState | ErasedTombstone
  deriving stock (Eq, Show)

data AssociationChange = AssociationChange
  { state :: !AssociationState,
    association :: !(Maybe ProjectAssociation),
    lifecycle :: !Text,
    current :: !(Maybe (RevisionId, Int64))
  }
  deriving stock (Eq, Show)

data ChangeRow = ChangeRow
  { position :: !Int64,
    publication :: !Text,
    state :: !Text,
    project :: !(Maybe Text),
    slug :: !(Maybe Text),
    lifecycle :: !Text,
    currentRevision :: !(Maybe Text),
    currentSequence :: !(Maybe Int64),
    recordedAt :: !UTCTime
  }

data Resolution
  = Resolved !RevisionRecord
  | -- | A pinned revision that was withdrawn. It never falls back to current.
    WithdrawnPin !RevisionRecord
  | -- | No such revision, or no current revision.
    NoRevision
  deriving stock (Eq, Show)

lifecycleText :: PublicationStatus -> Text
lifecycleText = \case
  Active -> "active"
  Archived -> "archived"
  Erased -> "erased"

stateText :: AssociationState -> Text
stateText = \case
  AssociatedState -> "associated"
  DissociatedState -> "dissociated"
  ErasedTombstone -> "erased"

readAssociationTx :: Text -> Tx.Transaction (Maybe ProjectAssociation)
readAssociationTx publication =
  Tx.statement publication $
    preparable
      "SELECT project, slug FROM hanmoto.publication_associations WHERE publication_id = $1"
      (Enc.param (Enc.nonNullable Enc.text))
      (Dec.rowMaybe (ProjectAssociation <$> column Dec.text <*> column Dec.text))

-- | The changes one committed event makes to the indexed facts, given the
-- association before the event and the state before and after it. 'True'
-- asks to erase the publication's earlier entries first.
associationChanges ::
  Maybe ProjectAssociation ->
  PublicationMutation ->
  Domain.PublicationEvent ->
  Maybe PublicationState ->
  PublicationState ->
  (Bool, [AssociationChange])
associationChanges before mutation event previous next = case (event, mutation) of
  (Domain.PublicationAssociated _, AssociateProject _ requested) ->
    (False, [change DissociatedState old | Just old <- [before], old /= requested] <> [change AssociatedState requested])
  (Domain.PublicationDissociated _, _) -> (False, [change DissociatedState old | Just old <- [before]])
  (Domain.PublicationErased _, _) -> (True, [AssociationChange ErasedTombstone Nothing "erased" Nothing])
  _
    | Just existing <- before,
      fmap facts previous /= Just (facts next) ->
        (False, [change AssociatedState existing])
    | otherwise -> (False, [])
  where
    facts state = (state.status, state.current)
    change kind value = AssociationChange kind (Just value) (lifecycleText next.status) currentOf
    currentOf = do
      revision <- next.current
      record <- lookupRevision next revision
      pure (revision, record.sequence)

-- | Append changes in commit order. Erasure removes the publication's earlier
-- entries and records its tombstone only if it ever had an entry.
recordAssociationChanges :: Text -> UTCTime -> (Bool, [AssociationChange]) -> Tx.Transaction ()
recordAssociationChanges _ _ (_, []) = pure ()
recordAssociationChanges publication recordedAt (erasePrior, changes) = do
  Tx.statement () $
    preparable "SELECT pg_advisory_xact_lock(hashtextextended('hanmoto.association_changes', 0))" Enc.noParams Dec.noResult
  keep <-
    if erasePrior
      then do
        removed <-
          Tx.statement publication $
            preparable
              "WITH removed AS (DELETE FROM hanmoto.association_changes WHERE publication_id = $1 RETURNING 1) SELECT count(*) FROM removed"
              (Enc.param (Enc.nonNullable Enc.text))
              (Dec.singleRow (column Dec.int8))
        pure (removed > 0)
      else pure True
  if keep then mapM_ insert changes else pure ()
  where
    insert change =
      Tx.statement
        ( object
            [ "publication" .= publication,
              "state" .= stateText change.state,
              "project" .= fmap (.project) change.association,
              "slug" .= fmap (.slug) change.association,
              "lifecycle" .= change.lifecycle,
              "revision" .= fmap (revisionIdText . fst) change.current,
              "sequence" .= fmap snd change.current,
              "recorded" .= recordedAt
            ]
        )
        $ preparable
          """
          INSERT INTO hanmoto.association_changes
            (publication_id, state, project, slug, lifecycle, current_revision, current_sequence, recorded_at)
          SELECT publication, state, project, slug, lifecycle, revision, sequence, recorded
          FROM jsonb_to_record($1) AS change(publication text, state text, project text, slug text,
            lifecycle text, revision text, sequence bigint, recorded timestamptz)
          """
          (Enc.param (Enc.nonNullable Enc.jsonb))
          Dec.noResult

readChangePage :: (Store :> es) => PageRequest -> Either CursorError (Eff es (Connection ChangeRow))
readChangePage page =
  runTransaction . Tx.statement () <$> paginate sortSpec page query decoder
  where
    sortSpec = SortSpec (KeyColumn "position" Asc (.position) int8Key :| [])
    query =
      """
      SELECT position, publication_id, state, project, slug, lifecycle,
             current_revision, current_sequence, recorded_at
      FROM hanmoto.association_changes
      """
    decoder =
      ChangeRow
        <$> column Dec.int8
        <*> column Dec.text
        <*> column Dec.text
        <*> Dec.column (Dec.nullable Dec.text)
        <*> Dec.column (Dec.nullable Dec.text)
        <*> column Dec.text
        <*> Dec.column (Dec.nullable Dec.text)
        <*> Dec.column (Dec.nullable Dec.int8)
        <*> column Dec.timestamptz

-- | The publication holding a slug in a canonical project, with its state.
readAssociated :: (Store :> es) => ProjectAssociation -> Eff es (Maybe (Text, PublicationState))
readAssociated association =
  runTransaction $
    Tx.statement (object ["project" .= association.project, "slug" .= association.slug]) $
      preparable
        """
        SELECT a.publication_id, p.state
        FROM hanmoto.publication_associations a
        JOIN hanmoto.publication_state p USING (publication_id)
        WHERE (a.project, a.slug) = ($1->>'project', $1->>'slug')
        """
        (Enc.param (Enc.nonNullable Enc.jsonb))
        (Dec.rowMaybe ((,) <$> column Dec.text <*> column (Dec.refine decodeState Dec.jsonb)))
  where
    decodeState value = case Json.fromJSON value of
      Json.Success decoded -> Right decoded
      Json.Error message -> Left (Text.pack message)

-- | Select the current revision, or the revision with the pinned sequence.
selectRevision :: PublicationState -> Maybe Int64 -> Resolution
selectRevision state = \case
  Nothing -> maybe NoRevision Resolved (state.current >>= lookupRevision state)
  Just pinned -> case find ((== pinned) . (.sequence)) (Map.elems state.revisions) of
    Just record | isJust record.withdrawnAt -> WithdrawnPin record
    Just record -> Resolved record
    Nothing -> NoRevision

column :: Dec.Value a -> Dec.Row a
column = Dec.column . Dec.nonNullable
