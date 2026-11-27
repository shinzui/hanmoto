{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Server.PolicyLinks (unlinked, markLinked, reconcilePolicyLinks) where

import Control.Concurrent (threadDelay)
import Data.KindID qualified as KindID
import Effectful (Eff, (:>))
import Hanmoto.Publication.Identity (PublicationId)
import Hanmoto.Server.Authority (AuthorityFailure)
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Error (StoreError)
import Kiroku.Store.Transaction (runTransaction)
import System.IO (hPutStrLn, stderr)

unlinked :: (Store :> es) => Eff es [PublicationId]
unlinked = runTransaction (Tx.statement () query)
  where
    query =
      preparable
        """
        SELECT publication_id FROM hanmoto.publication_state AS publication
        WHERE publication.state->>'status' <> 'Erased'
          AND NOT EXISTS (
            SELECT 1 FROM hanmoto.publication_policy_links AS linked
            WHERE linked.publication_id = publication.publication_id
          )
        ORDER BY publication_id
        LIMIT 100
        """
        Enc.noParams
        (Dec.rowList (Dec.column (Dec.nonNullable (Dec.refine decode Dec.text))))
    decode = either (const (Left "Invalid stored publication identity")) Right . KindID.parseText @"pub"

markLinked :: PublicationId -> Tx.Transaction ()
markLinked publication = Tx.statement (KindID.toText publication) query
  where
    query =
      preparable
        """
        INSERT INTO hanmoto.publication_policy_links (publication_id, linked_at)
        VALUES ($1, now())
        ON CONFLICT (publication_id) DO NOTHING
        """
        (Enc.param (Enc.nonNullable Enc.text))
        Dec.noResult

-- The En write is idempotent. A crash after that write leaves the batch
-- unmarked so the next server can retry it with the same tuples.
reconcilePolicyLinks ::
  IO (Either StoreError [PublicationId]) ->
  ([PublicationId] -> IO (Either AuthorityFailure ())) ->
  ([PublicationId] -> IO (Either StoreError ())) ->
  IO ()
reconcilePolicyLinks pending link mark = reconcile 1
  where
    reconcile seconds =
      pending >>= \case
        Left _ -> retry seconds "could not read pending links from PostgreSQL"
        Right [] -> pure ()
        Right publications ->
          link publications >>= \case
            Left _ -> retry seconds "could not write publication policy links to En"
            Right () ->
              mark publications >>= \case
                Left _ -> retry seconds "could not record linked publications in PostgreSQL"
                Right () -> reconcile 1
    retry seconds message = do
      hPutStrLn stderr ("Publication policy links: " <> message)
      threadDelay (seconds * 1_000_000)
      reconcile (min 300 (2 * seconds))
