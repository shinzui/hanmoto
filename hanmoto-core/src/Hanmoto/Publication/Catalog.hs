{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Publication.Catalog
  ( CatalogRow (..),
    CatalogFilter (..),
    RevisionRow (..),
    LabelRow (..),
    listCatalog,
    readCatalogRow,
    listRevisions,
    readLabelPage,
    writeCatalog,
    writeRevision,
    removeRevisions,
  )
where

import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hanmoto.Publication.Identity (CollectionId, PublicationId, RevisionId, parseRevisionId, revisionIdText)
import Hanmoto.Publication.Revision (ProjectAssociation (..), RevisionRecord (..))
import Hasql.Decoders qualified as Dec
import Hasql.DynamicStatements.Snippet (Snippet)
import Hasql.DynamicStatements.Snippet qualified as Snippet
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Hasql

data CatalogRow = CatalogRow
  { publication :: !Text,
    title :: !(Maybe Text),
    description :: !(Maybe Text),
    status :: !Text,
    owner :: !(Maybe Text),
    createdAt :: !UTCTime,
    updatedAt :: !UTCTime,
    current :: !(Maybe (RevisionId, Int64)),
    revisionCount :: !Int64,
    association :: !(Maybe ProjectAssociation),
    collection :: !(Maybe CollectionId),
    collectionTitle :: !(Maybe Text)
  }

data CatalogFilter = CatalogFilter
  { visible :: !(Maybe [PublicationId]),
    status :: !(Maybe Text),
    owner :: !(Maybe Text),
    titleQuery :: !(Maybe Text),
    collection :: !(Maybe CollectionId)
  }

data RevisionRow = RevisionRow
  { revision :: !RevisionId,
    sequence :: !Int64,
    digest :: !Text,
    author :: !Text,
    agentSession :: !(Maybe Text),
    publishedAt :: !UTCTime,
    withdrawnAt :: !(Maybe UTCTime),
    message :: !(Maybe Text)
  }

data LabelRow = LabelRow
  { label :: !Text,
    revision :: !Text,
    sequence :: !Int64
  }

readLabelPage :: (Store :> es) => PublicationId -> PageRequest -> Either CursorError (Eff es (Connection LabelRow))
readLabelPage publication page =
  runTransaction . Tx.statement () <$> paginate sortSpec page base decoder
  where
    sortSpec = SortSpec (KeyColumn "label_name" Asc (.label) textKey :| [])
    base =
      """
      SELECT l.label_name, r.revision_id, r.sequence
      FROM hanmoto.label_names l
      JOIN hanmoto.publication_state p USING (publication_id)
      JOIN hanmoto.publication_revisions r
        ON r.publication_id = p.publication_id AND r.revision_id = p.state->'labels'->>l.label_id
      WHERE r.withdrawn_at IS NULL AND l.publication_id =
      """
        <> " "
        <> Snippet.param (KindID.toText publication)
    decoder = LabelRow <$> column Dec.text <*> column Dec.text <*> column Dec.int8

listCatalog :: (Store :> es) => CatalogFilter -> PageRequest -> Either CursorError (Eff es (Connection CatalogRow))
listCatalog filters page =
  runTransaction . Tx.statement () <$> paginate catalogSort page query catalogDecoder
  where
    query =
      catalogBase
        <> " WHERE TRUE"
        <> foldMap visibleIds filters.visible
        <> foldMap ((" AND c.status = " <>) . Snippet.param) filters.status
        <> foldMap ((" AND c.owner = " <>) . Snippet.param) filters.owner
        <> foldMap titleContains filters.titleQuery
        <> foldMap ((" AND cm.collection_id = " <>) . Snippet.param . KindID.toText) filters.collection
    visibleIds publications =
      " AND c.publication_id = ANY ("
        <> Snippet.encoderAndParam (Enc.nonNullable (Enc.array (Enc.dimension foldl' (Enc.element (Enc.nonNullable Enc.text))))) (map KindID.toText publications)
        <> ")"
    titleContains fragment = " AND c.title ILIKE " <> Snippet.param ("%" <> Text.concatMap escape fragment <> "%") <> " ESCAPE E'\\\\'"
    escape character
      | character `elem` ['%', '_', '\\'] = Text.pack ['\\', character]
      | otherwise = Text.singleton character

readCatalogRow :: (Store :> es) => PublicationId -> Eff es (Maybe CatalogRow)
readCatalogRow publication =
  runTransaction (Tx.statement () (Snippet.toPreparableStatement query (Dec.rowMaybe catalogDecoder)))
  where
    query = catalogBase <> " WHERE c.publication_id = " <> Snippet.param (KindID.toText publication)

catalogBase :: Snippet
catalogBase =
  """
  SELECT c.publication_id, c.title, m.details->>'description', c.status, c.owner,
    c.created_at, c.updated_at, c.current_revision, c.current_sequence, c.revision_count,
    a.project, a.slug, cm.collection_id, col.title
  FROM hanmoto.publication_catalog c
  LEFT JOIN hanmoto.publication_metadata m USING (publication_id)
  LEFT JOIN hanmoto.publication_associations a USING (publication_id)
  LEFT JOIN hanmoto.collection_members cm USING (publication_id)
  LEFT JOIN hanmoto.collections col ON col.collection_id=cm.collection_id
  """

catalogSort :: SortSpec CatalogRow
catalogSort = SortSpec (KeyColumn "updated_at" Desc (.updatedAt) timestamptzKey :| [KeyColumn "publication_id" Asc (.publication) textKey])

catalogDecoder :: Dec.Row CatalogRow
catalogDecoder =
  CatalogRow
    <$> column Dec.text
    <*> optional Dec.text
    <*> optional Dec.text
    <*> column Dec.text
    <*> optional Dec.text
    <*> column Dec.timestamptz
    <*> column Dec.timestamptz
    <*> (liftA2 (,) <$> optional revisionId <*> optional Dec.int8)
    <*> column Dec.int8
    <*> (liftA2 ProjectAssociation <$> optional Dec.text <*> optional Dec.text)
    <*> optional (Dec.refine (either (Left . Text.pack . show) Right . KindID.parseText @"col") Dec.text)
    <*> optional Dec.text

listRevisions :: (Store :> es) => PublicationId -> Bool -> PageRequest -> Either CursorError (Eff es (Connection RevisionRow))
listRevisions publication includeWithdrawn page =
  runTransaction . Tx.statement () <$> paginate sortSpec page query revisionDecoder
  where
    sortSpec = SortSpec (KeyColumn "sequence" Desc (.sequence) int8Key :| [])
    query =
      """
      SELECT r.revision_id, r.sequence, r.digest, r.author, r.agent_session, r.published_at,
        r.withdrawn_at, m.details->>'message'
      FROM hanmoto.publication_revisions r
      LEFT JOIN hanmoto.revision_metadata m USING (publication_id, revision_id)
      WHERE r.publication_id =
      """
        <> " "
        <> Snippet.param (KindID.toText publication)
        <> if includeWithdrawn then mempty else " AND r.withdrawn_at IS NULL"
    revisionDecoder =
      RevisionRow
        <$> column revisionId
        <*> column Dec.int8
        <*> column Dec.text
        <*> column Dec.text
        <*> optional Dec.text
        <*> column Dec.timestamptz
        <*> optional Dec.timestamptz
        <*> optional Dec.text

column :: Dec.Value a -> Dec.Row a
column = Dec.column . Dec.nonNullable

optional :: Dec.Value a -> Dec.Row (Maybe a)
optional = Dec.column . Dec.nullable

revisionId :: Dec.Value RevisionId
revisionId = Dec.refine parseRevisionId Dec.text

writeCatalog :: Text -> Tx.Transaction ()
writeCatalog publication = Tx.statement publication statement
  where
    statement =
      preparable
        """
        INSERT INTO hanmoto.publication_catalog
          (publication_id, title, status, owner, created_at, updated_at, current_revision, current_sequence, revision_count)
        SELECT
          p.publication_id,
          CASE WHEN p.state->>'status' <> 'Erased' THEN m.details->>'title' END,
          lower(p.state->>'status'),
          p.state->>'owner',
          CASE WHEN p.stream_version = 1 THEN (p.state->>'lastChangedAt')::timestamptz
               ELSE LEAST(COALESCE(stream.created_at, (
                 SELECT min((revision.value->>'publishedAt')::timestamptz)
                 FROM jsonb_each(p.state->'revisions') AS revision
               )), (p.state->>'lastChangedAt')::timestamptz) END,
          (p.state->>'lastChangedAt')::timestamptz,
          p.state->>'current',
          (p.state->'revisions'->(p.state->>'current')->>'sequence')::bigint,
          (SELECT count(*) FROM jsonb_object_keys(p.state->'revisions'))
        FROM hanmoto.publication_state p
        LEFT JOIN hanmoto.publication_metadata m USING (publication_id)
        LEFT JOIN kiroku.streams stream ON stream.stream_name = 'publication-' || p.publication_id
        WHERE p.publication_id = $1
        ON CONFLICT (publication_id) DO UPDATE SET
          title = excluded.title, status = excluded.status, owner = excluded.owner,
          updated_at = excluded.updated_at, current_revision = excluded.current_revision,
          current_sequence = excluded.current_sequence, revision_count = excluded.revision_count
        """
        (Enc.param (Enc.nonNullable Enc.text))
        Dec.noResult

writeRevision :: Text -> RevisionRecord -> Tx.Transaction ()
writeRevision publication row =
  Tx.statement () (Snippet.toStatement query Dec.noResult)
  where
    query =
      """
      INSERT INTO hanmoto.publication_revisions
        (publication_id, sequence, revision_id, digest, author, agent_session, published_at, withdrawn_at)
      VALUES (
      """
        <> Snippet.param publication
        <> ", "
        <> Snippet.param row.sequence
        <> ", "
        <> Snippet.param (revisionIdText row.revisionId)
        <> ", "
        <> Snippet.param row.digest
        <> ", "
        <> Snippet.param row.author
        <> ", "
        <> Snippet.param row.agentSession
        <> ", "
        <> Snippet.param row.publishedAt
        <> ", "
        <> Snippet.param row.withdrawnAt
        <> ") "
        <> "ON CONFLICT (publication_id, sequence) DO UPDATE SET withdrawn_at = excluded.withdrawn_at"

removeRevisions :: Text -> Tx.Transaction ()
removeRevisions publication = Tx.statement publication statement
  where
    statement =
      preparable
        "DELETE FROM hanmoto.publication_revisions WHERE publication_id = $1"
        (Enc.param (Enc.nonNullable Enc.text))
        Dec.noResult
