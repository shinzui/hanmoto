module Hanmoto.Publication.Identity
  ( PublicationId,
    RevisionId,
    revisionIdText,
    parseRevisionId,
    newRevisionId,
    ShareId,
    RevisionSequence,
    revisionSequence,
    sequenceNumber,
  )
where

import Data.Int (Int64)
import Data.KindID (KindID)
import Data.KindID qualified as KindID
import Data.Text qualified as Text
import Hanmoto.Generated.Nominals (RevisionId, parseRevisionId, revisionIdText)

type PublicationId = KindID "pub"

newRevisionId :: IO RevisionId
newRevisionId =
  KindID.genKindID @"rev" >>= either (fail . Text.unpack) pure . parseRevisionId . KindID.toText

type ShareId = KindID "share"

newtype RevisionSequence = RevisionSequence Int64
  deriving stock (Eq, Ord, Show)

revisionSequence :: Int64 -> Maybe RevisionSequence
revisionSequence number
  | number > 0 = Just (RevisionSequence number)
  | otherwise = Nothing

sequenceNumber :: RevisionSequence -> Int64
sequenceNumber (RevisionSequence number) = number
