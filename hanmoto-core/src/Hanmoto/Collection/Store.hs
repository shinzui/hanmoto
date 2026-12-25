{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Collection.Store (CollectionRow (..), CollectionOrder (..), CollectionFilter (..), CollectionState (..), SuggestionRow (..), listCollections, suggestCollections, readCollection, collectionState, insertCollection, renameCollectionRow, setCollectionOwner, entombCollection, readMembership, putMembership, deleteMembership, releaseMembers) where

import Data.Aeson (object, (.=))
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List.NonEmpty (NonEmpty (..))
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hanmoto.Publication.Identity (CollectionId, PublicationId)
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

data CollectionRow = CollectionRow
  { collection :: !Text,
    title :: !Text,
    description :: !(Maybe Text),
    owner :: !Text,
    createdAt :: !UTCTime,
    updatedAt :: !UTCTime,
    publicationCount :: !Int64,
    titleKey :: !Text
  }

data SuggestionRow = SuggestionRow {collection :: !Text, title :: !Text, owner :: !Text}

data CollectionOrder = ByUpdated | ByTitle

data CollectionFilter = CollectionFilter {visible :: !(Set CollectionId), search :: !(Maybe Text)}

data CollectionState = CollectionActive | CollectionTombstone
  deriving stock (Eq, Show)

base :: Snippet
base =
  """
  SELECT c.collection_id,c.title,c.description,c.owner,c.created_at,c.updated_at,
  (SELECT count(*) FROM hanmoto.collection_members m WHERE m.collection_id=c.collection_id),
  left(lower(btrim(c.title)),100) AS title_key
  FROM hanmoto.collections c WHERE c.status='active'
  """

decoder :: Dec.Row CollectionRow
decoder =
  CollectionRow
    <$> column Dec.text
    <*> column Dec.text
    <*> Dec.column (Dec.nullable Dec.text)
    <*> column Dec.text
    <*> column Dec.timestamptz
    <*> column Dec.timestamptz
    <*> column Dec.int8
    <*> column Dec.text

column :: Dec.Value a -> Dec.Row a
column = Dec.column . Dec.nonNullable

listCollections :: (Store :> es) => CollectionOrder -> CollectionFilter -> PageRequest -> Either CursorError (Eff es (Connection CollectionRow))
listCollections order filters page = runTransaction . Tx.statement () <$> paginate sortSpec page query decoder
  where
    sortSpec = SortSpec (primary :| [KeyColumn "collection_id" Asc (.collection) textKey])
    primary = case order of
      ByUpdated -> KeyColumn "updated_at" Desc (.updatedAt) timestamptzKey
      ByTitle -> KeyColumn "title_key" Asc (.titleKey) textKey
    query = base <> visibleIds filters.visible <> foldMap titleContains filters.search

suggestCollections :: (Store :> es) => Set CollectionId -> Maybe Text -> Int64 -> Eff es [SuggestionRow]
suggestCollections visible search limit =
  runTransaction $ Tx.statement () (Snippet.toPreparableStatement query (Dec.rowList row))
  where
    row = SuggestionRow <$> column Dec.text <*> column Dec.text <*> column Dec.text
    query =
      "SELECT c.collection_id,c.title,c.owner FROM hanmoto.collections c WHERE c.status='active'"
        <> visibleIds visible
        <> maybe " ORDER BY c.updated_at DESC, c.collection_id" ranked search
        <> " LIMIT "
        <> Snippet.param limit
    ranked fragment =
      let prefix = escape fragment <> "%"
       in titleContains fragment
            <> " ORDER BY CASE WHEN btrim(c.title)"
            <> matches prefix
            <> " THEN 0"
            <> " WHEN btrim(c.title)"
            <> matches ("% " <> prefix)
            <> " THEN 1 ELSE 2 END,"
            <> " lower(btrim(c.title)), c.collection_id"

visibleIds :: Set CollectionId -> Snippet
visibleIds ids =
  " AND c.collection_id = ANY ("
    <> Snippet.encoderAndParam (Enc.nonNullable (Enc.array (Enc.dimension foldl' (Enc.element (Enc.nonNullable Enc.text))))) (map KindID.toText (Set.toList ids))
    <> ")"

titleContains :: Text -> Snippet
titleContains fragment = " AND c.title" <> matches ("%" <> escape fragment <> "%")

matches :: Text -> Snippet
matches pat = " ILIKE " <> Snippet.param pat <> " ESCAPE E'\\\\'"

escape :: Text -> Text
escape = Text.concatMap $ \character ->
  if elem character ['%', '_', '\\']
    then Text.pack ['\\', character]
    else Text.singleton character

readCollection :: (Store :> es) => CollectionId -> Eff es (Maybe CollectionRow) -- active rows only
readCollection c = runTransaction (Tx.statement () (Snippet.toPreparableStatement (base <> " AND c.collection_id=" <> Snippet.param (KindID.toText c)) (Dec.rowMaybe decoder)))

textParam :: Enc.Params Text
textParam = Enc.param (Enc.nonNullable Enc.text)

collectionState :: (Store :> es) => CollectionId -> Eff es (Maybe CollectionState)
collectionState c = runTransaction $ Tx.statement (KindID.toText c) $ preparable "SELECT status='active' FROM hanmoto.collections WHERE collection_id=$1" textParam (Dec.rowMaybe ((\active -> if active then CollectionActive else CollectionTombstone) <$> column Dec.bool))

insertCollection :: CollectionId -> Text -> Maybe Text -> Text -> Text -> UTCTime -> Tx.Transaction () -- title, description, owner, creator
insertCollection c title description owner creator instant =
  Tx.statement (object ["id" .= c, "title" .= title, "description" .= description, "owner" .= owner, "creator" .= creator, "instant" .= instant]) $
    preparable
      """
      INSERT INTO hanmoto.collections (collection_id,title,description,status,owner,created_by,created_at,updated_at)
      SELECT id,title,description,'active',owner,creator,instant,instant
      FROM jsonb_to_record($1) AS r(id text,title text,description text,owner text,creator text,instant timestamptz)
      """
      (Enc.param (Enc.nonNullable Enc.jsonb))
      Dec.noResult

renameCollectionRow :: CollectionId -> Text -> Maybe Text -> Tx.Transaction Bool
renameCollectionRow c title description =
  Tx.statement (object ["id" .= c, "title" .= title, "description" .= description]) $
    preparable
      """
      UPDATE hanmoto.collections SET title=$1->>'title', description=$1->>'description'
      WHERE collection_id=$1->>'id' AND status='active'
        AND (title,description) IS DISTINCT FROM ($1->>'title',$1->>'description')
      """
      (Enc.param (Enc.nonNullable Enc.jsonb))
      ((> 0) <$> Dec.rowsAffected)

setCollectionOwner :: CollectionId -> Text -> Tx.Transaction ()
setCollectionOwner c owner =
  Tx.statement (object ["id" .= c, "owner" .= owner]) $
    preparable "UPDATE hanmoto.collections SET owner=$1->>'owner' WHERE collection_id=$1->>'id' AND status='active'" (Enc.param (Enc.nonNullable Enc.jsonb)) Dec.noResult

entombCollection :: CollectionId -> Tx.Transaction ()
entombCollection c =
  Tx.statement (KindID.toText c) $
    preparable "UPDATE hanmoto.collections SET status='deleted', title=NULL, description=NULL WHERE collection_id=$1" textParam Dec.noResult

collectionDecoder :: Dec.Row CollectionId
collectionDecoder = column (Dec.refine (either (Left . Text.pack . show) Right . KindID.parseText @"col") Dec.text)

readMembership :: PublicationId -> Tx.Transaction (Maybe CollectionId)
readMembership p =
  Tx.statement (KindID.toText p) $
    preparable "SELECT collection_id FROM hanmoto.collection_members WHERE publication_id=$1" textParam (Dec.rowMaybe collectionDecoder)

putMembership :: PublicationId -> CollectionId -> Text -> UTCTime -> Tx.Transaction Bool -- upsert; True if the row changed
putMembership p c who instant =
  Tx.statement (object ["pub" .= p, "col" .= c, "actor" .= who, "instant" .= instant]) $
    preparable
      """
      INSERT INTO hanmoto.collection_members AS m (publication_id,collection_id,added_by,added_at)
      SELECT pub,col,actor,instant FROM jsonb_to_record($1) AS r(pub text,col text,actor text,instant timestamptz)
      ON CONFLICT (publication_id) DO UPDATE SET collection_id=excluded.collection_id,added_by=excluded.added_by,added_at=excluded.added_at
      WHERE m.collection_id <> excluded.collection_id
      """
      (Enc.param (Enc.nonNullable Enc.jsonb))
      ((> 0) <$> Dec.rowsAffected)

deleteMembership :: PublicationId -> Tx.Transaction (Maybe CollectionId) -- the collection it left
deleteMembership p =
  Tx.statement (KindID.toText p) $
    preparable "DELETE FROM hanmoto.collection_members WHERE publication_id=$1 RETURNING collection_id" textParam (Dec.rowMaybe collectionDecoder)

releaseMembers :: CollectionId -> Tx.Transaction [PublicationId] -- delete all, return them
releaseMembers c =
  Tx.statement (KindID.toText c) $
    preparable
      "DELETE FROM hanmoto.collection_members WHERE collection_id=$1 RETURNING publication_id"
      textParam
      (Dec.rowList (column (Dec.refine (either (Left . Text.pack . show) Right . KindID.parseText @"pub") Dec.text)))
