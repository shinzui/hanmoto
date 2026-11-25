module Hanmoto.Publication.EventFields
  ( AgentSession (..),
    BlobDigests (..),
    ReplacementRevision (..),
  )
where

import Data.Text (Text)
import Hanmoto.Generated.Nominals (RevisionId)
import Keiki.Shape (CanonicalTypeName (..))

newtype AgentSession = AgentSession (Maybe Text)
  deriving stock (Eq, Show)

instance CanonicalTypeName AgentSession where
  canonicalTypeName _ = "hanmoto.publication.AgentSession.v1"

newtype BlobDigests = BlobDigests [Text]
  deriving stock (Eq, Show)

instance CanonicalTypeName BlobDigests where
  canonicalTypeName _ = "hanmoto.publication.BlobDigests.v1"

newtype ReplacementRevision = ReplacementRevision (Maybe RevisionId)
  deriving stock (Eq, Show)

instance CanonicalTypeName ReplacementRevision where
  canonicalTypeName _ = "hanmoto.publication.ReplacementRevision.v1"
