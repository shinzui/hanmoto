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
  )
where

import Control.Monad (forM_, void)
import Data.Aeson (Value, object, (.=))
import Data.Int (Int64)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hanmoto.Api.Publication.Access qualified as Api
import Hanmoto.Integration.Events qualified as Integration
import Hanmoto.Publication.Activity qualified as Activity
import Hasql.Decoders qualified as Dec
import Hasql.DynamicStatements.Snippet qualified as Snippet
import Hasql.Encoders qualified as Enc
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Hasql (KeyColumn (..), SortDirection (..), SortSpec (..), paginate, textKey, timestamptzKey)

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
  runTransaction . Tx.statement () <$> paginate sortSpec page base shareViewDecoder
  where
    sortSpec = SortSpec (KeyColumn "created_at" Desc (.createdAt) timestamptzKey :| [KeyColumn "share_id" Asc (.share) textKey])
    base =
      """
      SELECT share_id, audience, revision_id, revision_id IS NULL, note, creator,
             created_at, expires_at, state.effective_status, revoked_at
      FROM hanmoto.share_links
      CROSS JOIN LATERAL (
        SELECT CASE WHEN status = 'revoked' THEN 'revoked' WHEN expires_at >
      """
        <> " "
        <> Snippet.param instant
        <> " THEN 'active' ELSE 'expired' END AS effective_status) state"
        <> " WHERE publication_id = "
        <> Snippet.param publication
        <> " AND created_at IS NOT NULL AND status <> 'pending'"
        <> case status of
          Api.AnyShareStatus -> mempty
          Api.FilterShareStatus selected -> " AND state.effective_status = " <> Snippet.param (statusName selected)
    statusName = \case
      Api.ShareLinkActive -> "active" :: Text
      Api.ShareLinkExpired -> "expired"
      Api.ShareLinkRevoked -> "revoked"
    shareViewDecoder =
      Api.ShareView
        <$> column Dec.text
        <*> column (Dec.refine audienceName Dec.text)
        <*> Dec.column (Dec.nullable Dec.text)
        <*> column Dec.bool
        <*> Dec.column (Dec.nullable Dec.text)
        <*> column Dec.text
        <*> column Dec.timestamptz
        <*> column Dec.timestamptz
        <*> column (Dec.refine statusValue Dec.text)
        <*> Dec.column (Dec.nullable Dec.timestamptz)
    audienceName = \case
      "Internal" -> Right Api.Internal
      "External" -> Right Api.External
      _ -> Left "Unknown share audience"
    statusValue = \case
      "active" -> Right Api.ShareLinkActive
      "expired" -> Right Api.ShareLinkExpired
      "revoked" -> Right Api.ShareLinkRevoked
      _ -> Left "Unknown share status"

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
