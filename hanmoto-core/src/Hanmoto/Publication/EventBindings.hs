module Hanmoto.Publication.EventBindings
  ( agentSessionBinding,
    agentSessionFixtures,
    blobDigestsBinding,
    blobDigestsFixtures,
    replacementRevisionBinding,
    replacementRevisionFixtures,
  )
where

import Data.List.NonEmpty (NonEmpty (..))
import Hanmoto.Generated.Nominals (parseRevisionId)
import Hanmoto.Generated.Structural.Shape.AgentSession (AgentSessionShape)
import Hanmoto.Generated.Structural.Shape.BlobDigests (BlobDigestsShape)
import Hanmoto.Generated.Structural.Shape.ReplacementRevision (ReplacementRevisionShape)
import Hanmoto.Publication.EventFields
import Keiro.Codec.Structural (FixtureCases (..), StructuralBinding (..))

agentSessionBinding :: StructuralBinding AgentSession AgentSessionShape
agentSessionBinding = StructuralBinding (\(AgentSession value) -> value) AgentSession

agentSessionFixtures :: FixtureCases AgentSession
agentSessionFixtures =
  FixtureCases (("human", AgentSession Nothing) :| [("agent", AgentSession (Just "session-fixture"))])

blobDigestsBinding :: StructuralBinding BlobDigests BlobDigestsShape
blobDigestsBinding = StructuralBinding (\(BlobDigests values) -> values) BlobDigests

blobDigestsFixtures :: FixtureCases BlobDigests
blobDigestsFixtures =
  FixtureCases $
    ("empty", BlobDigests []) :| [("file", BlobDigests ["e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"])]

replacementRevisionBinding :: StructuralBinding ReplacementRevision ReplacementRevisionShape
replacementRevisionBinding = StructuralBinding (\(ReplacementRevision value) -> value) ReplacementRevision

replacementRevisionFixtures :: FixtureCases ReplacementRevision
replacementRevisionFixtures =
  FixtureCases $
    ("no replacement", ReplacementRevision Nothing) :| [("replacement", ReplacementRevision (Just revision))]
  where
    revision = either (error . show) id (parseRevisionId "rev_01h455vb4pex5vsknk084sn02q")
