module Hanmoto.Publication.Identity
  ( PublicationId,
    RevisionId,
    ShareId,
    RevisionSequence,
    revisionSequence,
    sequenceNumber,
  )
where

import Data.Int (Int64)
import Data.KindID (KindID)

type PublicationId = KindID "pub"

type RevisionId = KindID "rev"

type ShareId = KindID "share"

newtype RevisionSequence = RevisionSequence Int64
  deriving stock (Eq, Ord, Show)

revisionSequence :: Int64 -> Maybe RevisionSequence
revisionSequence number
  | number > 0 = Just (RevisionSequence number)
  | otherwise = Nothing

sequenceNumber :: RevisionSequence -> Int64
sequenceNumber (RevisionSequence number) = number
