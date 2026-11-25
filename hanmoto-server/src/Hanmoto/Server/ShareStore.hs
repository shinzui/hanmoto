{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Server.ShareStore
  ( Share (..),
    ShareStatus (..),
    reserveShare,
    activateShare,
    revokeShare,
    lookupShare,
    activeFollowCount,
  )
where

import Data.Aeson (Value, object, (.=))
import Data.Int (Int64)
import Data.Text (Text)
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)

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

activateShare :: (Store :> es) => Text -> UTCTime -> Eff es ()
activateShare identifier instant =
  query
    (object ["share" .= identifier, "now" .= instant])
    """
    WITH activated AS (
      UPDATE hanmoto.share_links SET status = 'active'
      WHERE share_id = ($1->>'share') AND status = 'pending'
      RETURNING *
    )
    INSERT INTO hanmoto.share_facts(share_id, publication_id, kind, actor, recorded_at, revision_id, audience, expires_at)
    SELECT share_id, publication_id, 'created', creator, ($1->>'now')::timestamptz, revision_id, audience, expires_at
    FROM activated
    """
    Dec.noResult

revokeShare :: (Store :> es) => Text -> Text -> Text -> UTCTime -> Eff es Bool
revokeShare publication identifier actor instant =
  query
    (object ["pub" .= publication, "share" .= identifier, "actor" .= actor, "now" .= instant])
    """
    WITH revoked AS (
      UPDATE hanmoto.share_links SET status = 'revoked', token_digest = NULL, note = NULL
      WHERE share_id = ($1->>'share') AND publication_id = ($1->>'pub') AND status <> 'revoked'
      RETURNING *
    ), fact AS (
      INSERT INTO hanmoto.share_facts(share_id, publication_id, kind, actor, recorded_at, revision_id, audience, expires_at)
      SELECT share_id, publication_id, 'revoked', $1->>'actor', ($1->>'now')::timestamptz, revision_id, audience, expires_at
      FROM revoked
    )
    SELECT EXISTS (SELECT 1 FROM hanmoto.share_links WHERE share_id = ($1->>'share') AND publication_id = ($1->>'pub'))
    """
    (Dec.singleRow (column Dec.bool))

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
