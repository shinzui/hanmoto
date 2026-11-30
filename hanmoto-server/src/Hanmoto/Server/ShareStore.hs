{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Server.ShareStore
  ( Share (..),
    ShareStatus (..),
    reserveShare,
    activateShare,
    revokeShare,
    lookupShare,
    activeFollowCount,
    listShares,
    listCreatorShares,
    listAdminShares,
  )
where

import Control.Monad (forM_, void)
import Data.Aeson (Value, object, (.=))
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hanmoto.Api.Publication.Access qualified as Api
import Hanmoto.Integration.Events qualified as Integration
import Hanmoto.Publication.Activity qualified as Activity
import Hanmoto.Publication.Identity (PublicationId)
import Hasql.Decoders qualified as Dec
import Hasql.DynamicStatements.Snippet qualified as Snippet
import Hasql.Encoders qualified as Enc
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Hasql (KeyColumn (..), SortDirection (..), SortSpec (..), paginate, textKey, timestamptzKey)
import Servant.API (parseUrlPiece, toUrlPiece)

data ShareStatus = Pending | Active | Revoked
  deriving stock (Eq)

data Share = Share
  { identifier :: !Text,
    publication :: !Text,
    revision :: !(Maybe Text),
    audience :: !Text,
    expiresAt :: !UTCTime,
    state :: !ShareStatus
  }

reserveShare :: (Store :> es) => Text -> Text -> Text -> Text -> Text -> Text -> Maybe Text -> Text -> Maybe Text -> UTCTime -> Eff es (Maybe Share)
reserveShare publication creator key fingerprint identifier digest revision audience note expiry =
  query
    ( object
        [ "publication" .= publication,
          "creator" .= creator,
          "key" .= key,
          "fingerprint" .= fingerprint,
          "share" .= identifier,
          "digest" .= digest,
          "revision" .= revision,
          "audience" .= audience,
          "note" .= note,
          "expiry" .= expiry
        ]
    )
    """
    INSERT INTO hanmoto.share_links AS share
      (publication_id, creator, operation_key, request_digest, share_id, token_digest, revision_id, audience, note, expires_at, status)
    SELECT publication, creator, key, fingerprint, share, digest, revision, audience, note, expiry, 'pending'
    FROM jsonb_to_record($1) AS request(publication text, creator text, key text, fingerprint text,
        share text, digest text, revision text, audience text, note text, expiry timestamptz)
    ON CONFLICT (publication_id, creator, operation_key) DO UPDATE
       SET token_digest = CASE WHEN share.status = 'pending' THEN excluded.token_digest ELSE share.token_digest END
       WHERE share.request_digest = excluded.request_digest
    RETURNING share_id, publication_id, revision_id, audience, expires_at, status
    """
    (Dec.rowMaybe shareRow)

activateShare :: (Store :> es) => Bool -> Text -> UTCTime -> Eff es ()
activateShare administrative identifier instant =
  runTransaction $ do
    fact <-
      Tx.statement (object ["share" .= identifier, "now" .= instant]) $
        statement
          """
          WITH activated AS (
            UPDATE hanmoto.share_links SET status = 'active', created_at = ($1->>'now')::timestamptz
            WHERE share_id = ($1->>'share') AND status = 'pending'
            RETURNING share_id, publication_id, creator, revision_id, audience, expires_at
          )
          INSERT INTO hanmoto.share_facts(share_id, publication_id, kind, actor, recorded_at, revision_id, audience, expires_at)
          SELECT share_id, publication_id, 'created', creator, ($1->>'now')::timestamptz, revision_id, audience, expires_at
          FROM activated
          RETURNING sequence, share_id, publication_id, actor, recorded_at, revision_id, audience, expires_at
          """
          (Dec.rowMaybe factRow)
    forM_ fact (record administrative Integration.ShareCreatedFact)

revokeShare :: (Store :> es) => Bool -> Text -> Text -> Text -> UTCTime -> Eff es Bool
revokeShare administrative publication identifier actor instant =
  runTransaction $ do
    fact <-
      Tx.statement input $
        statement
          """
          WITH revoked AS (
            UPDATE hanmoto.share_links SET status = 'revoked', token_digest = NULL, note = NULL, revoked_at = ($1->>'now')::timestamptz
            WHERE share_id = ($1->>'share') AND publication_id = ($1->>'pub') AND status <> 'revoked'
            RETURNING share_id, publication_id, revision_id, audience, expires_at
          )
          INSERT INTO hanmoto.share_facts(share_id, publication_id, kind, actor, recorded_at, revision_id, audience, expires_at)
          SELECT share_id, publication_id, 'revoked', $1->>'actor', ($1->>'now')::timestamptz, revision_id, audience, expires_at
          FROM revoked
          RETURNING sequence, share_id, publication_id, actor, recorded_at, revision_id, audience, expires_at
          """
          (Dec.rowMaybe factRow)
    case fact of
      Just row -> True <$ record administrative Integration.ShareRevokedFact row
      Nothing ->
        Tx.statement input $
          statement
            "SELECT EXISTS (SELECT 1 FROM hanmoto.share_links WHERE share_id = ($1->>'share') AND publication_id = ($1->>'pub'))"
            (Dec.singleRow (column Dec.bool))
  where
    input = object ["pub" .= publication, "share" .= identifier, "actor" .= actor, "now" .= instant]

data ShareFact = ShareFact !Int64 !Text !Text !Text !UTCTime !(Maybe Text) !Text !UTCTime

factRow :: Dec.Row ShareFact
factRow =
  ShareFact
    <$> column Dec.int8
    <*> column Dec.text
    <*> column Dec.text
    <*> column Dec.text
    <*> column Dec.timestamptz
    <*> Dec.column (Dec.nullable Dec.text)
    <*> column Dec.text
    <*> column Dec.timestamptz

-- | Record the activity entry and the public fact with the share fact.
record :: Bool -> Integration.ShareFactKind -> ShareFact -> Tx.Transaction ()
record administrative kind (ShareFact sequenceNumber share publication actor instant revision audience expiry) = do
  void $
    Activity.recordActivity $
      Activity.ActivityRecord publication ("share:" <> Text.pack (show sequenceNumber)) instant activityKind actor Nothing revision Nothing administrative $
        object ["share" .= share, "audience" .= audience, "expiresAt" .= expiry]
  Integration.appendFactTx (Integration.shareFactIdentity kind share) (Integration.shareFact kind share publication actor instant revision audience expiry)
  where
    activityKind = case kind of
      Integration.ShareCreatedFact -> Activity.ShareCreated
      Integration.ShareRevokedFact -> Activity.ShareRevoked

lookupShare :: (Store :> es) => Text -> UTCTime -> Eff es (Maybe Share)
lookupShare digest instant =
  query
    (object ["digest" .= digest, "now" .= instant])
    """
    SELECT share_id, publication_id, revision_id, audience, expires_at, status
    FROM hanmoto.share_links
    WHERE token_digest = ($1->>'digest') AND status = 'active' AND expires_at > ($1->>'now')::timestamptz
    """
    (Dec.rowMaybe shareRow)

activeFollowCount :: (Store :> es) => Text -> UTCTime -> Eff es Int64
activeFollowCount publication instant =
  query
    (object ["pub" .= publication, "now" .= instant])
    """
    SELECT COUNT(*) FROM hanmoto.share_links
    WHERE publication_id = ($1->>'pub') AND status = 'active' AND audience = 'External'
      AND revision_id IS NULL AND expires_at > ($1->>'now')::timestamptz
    """
    (Dec.singleRow (column Dec.int8))

listShares :: (Store :> es) => Text -> UTCTime -> Api.ShareStatusFilter -> PageRequest -> Either CursorError (Eff es (Connection Api.ShareView))
listShares publication instant status page =
  sharePage (.createdAt) (.share) page base shareViewDecoder
  where
    base = shareListing "" "" instant status <> " AND link.publication_id = " <> Snippet.param publication

listCreatorShares :: (Store :> es) => Text -> [PublicationId] -> UTCTime -> Api.ShareStatusFilter -> PageRequest -> Either CursorError (Eff es (Connection Api.PublicationShareView))
listCreatorShares creator publications instant status page =
  publicationSharePage page (publicationShareListing instant status <> visible <> " AND link.creator = " <> Snippet.param creator)
  where
    visible =
      " AND c.status = 'active' AND c.publication_id = ANY ("
        <> Snippet.encoderAndParam (Enc.nonNullable (Enc.array (Enc.dimension foldl' (Enc.element (Enc.nonNullable Enc.text))))) (map KindID.toText publications)
        <> ")"

listAdminShares :: (Store :> es) => Maybe Text -> Maybe Text -> Maybe Api.ShareAudience -> UTCTime -> Api.ShareStatusFilter -> PageRequest -> Either CursorError (Eff es (Connection Api.PublicationShareView))
listAdminShares owner publication audience instant status page =
  publicationSharePage page $
    publicationShareListing instant status
      <> foldMap ((" AND c.owner = " <>) . Snippet.param) owner
      <> foldMap ((" AND link.publication_id = " <>) . Snippet.param) publication
      <> foldMap ((" AND link.audience = " <>) . Snippet.param . toUrlPiece) audience

publicationSharePage :: (Store :> es) => PageRequest -> Snippet.Snippet -> Either CursorError (Eff es (Connection Api.PublicationShareView))
publicationSharePage page base = sharePage (.createdAt) (.share) page base decoder
  where
    decoder = extend <$> shareViewDecoder <*> column Dec.text <*> Dec.column (Dec.nullable Dec.text)
    extend view publication title =
      Api.PublicationShareView publication title view.share view.audience view.revision view.followCurrent view.note view.creator view.createdAt view.expiresAt view.status view.revokedAt

sharePage :: (Store :> es) => (a -> UTCTime) -> (a -> Text) -> PageRequest -> Snippet.Snippet -> Dec.Row a -> Either CursorError (Eff es (Connection a))
sharePage createdAt identifier page base decoder =
  runTransaction . Tx.statement () <$> paginate sortSpec page base decoder
  where
    sortSpec = SortSpec (KeyColumn "created_at" Desc createdAt timestamptzKey :| [KeyColumn "share_id" Asc identifier textKey])

publicationShareListing :: UTCTime -> Api.ShareStatusFilter -> Snippet.Snippet
publicationShareListing =
  shareListing ", link.publication_id, c.title" " LEFT JOIN hanmoto.publication_catalog c ON c.publication_id = link.publication_id"

shareListing :: Snippet.Snippet -> Snippet.Snippet -> UTCTime -> Api.ShareStatusFilter -> Snippet.Snippet
shareListing fields joins instant status =
  """
  SELECT link.share_id, link.audience, link.revision_id, link.revision_id IS NULL, link.note,
         link.creator, link.created_at, link.expires_at, state.effective_status, link.revoked_at
  """
    <> fields
    <> " FROM hanmoto.share_links link"
    <> joins
    <> """

       CROSS JOIN LATERAL (
         SELECT CASE WHEN link.status = 'revoked' THEN 'revoked' WHEN link.expires_at >
       """
    <> " "
    <> Snippet.param instant
    <> " THEN 'active' ELSE 'expired' END AS effective_status) state"
    <> " WHERE link.created_at IS NOT NULL AND link.status <> 'pending'"
    <> case status of
      Api.AnyShareStatus -> mempty
      Api.FilterShareStatus selected -> " AND state.effective_status = " <> Snippet.param (toUrlPiece selected)

shareViewDecoder :: Dec.Row Api.ShareView
shareViewDecoder =
  Api.ShareView
    <$> column Dec.text
    <*> column (Dec.refine parseUrlPiece Dec.text)
    <*> Dec.column (Dec.nullable Dec.text)
    <*> column Dec.bool
    <*> Dec.column (Dec.nullable Dec.text)
    <*> column Dec.text
    <*> column Dec.timestamptz
    <*> column Dec.timestamptz
    <*> column (Dec.refine parseUrlPiece Dec.text)
    <*> Dec.column (Dec.nullable Dec.timestamptz)

shareRow :: Dec.Row Share
shareRow =
  Share
    <$> column Dec.text
    <*> column Dec.text
    <*> Dec.column (Dec.nullable Dec.text)
    <*> column Dec.text
    <*> column Dec.timestamptz
    <*> column (Dec.refine status Dec.text)
  where
    status = \case
      "pending" -> Right Pending
      "active" -> Right Active
      "revoked" -> Right Revoked
      _ -> Left "Unknown share status"

column :: Dec.Value a -> Dec.Row a
column = Dec.column . Dec.nonNullable

query :: (Store :> es) => Value -> Text -> Dec.Result a -> Eff es a
query parameters sql decoder = runTransaction (Tx.statement parameters (statement sql decoder))

statement :: Text -> Dec.Result a -> Statement Value a
statement sql = preparable sql (Enc.param (Enc.nonNullable Enc.jsonb))
