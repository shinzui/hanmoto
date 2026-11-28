module Hanmoto.Publication.BehaviorHoles (behaviorWitnesses) where

import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Time (UTCTime (..), fromGregorian)
import Hanmoto.Generated.Nominals (parseLabelId, parseRevisionId)
import Hanmoto.Publication.EventFields
import Hanmoto.Publication.Generated.BehaviorContract
import Hanmoto.Publication.Generated.Domain

behaviorWitnesses :: [BehaviorWitness]
behaviorWitnesses = map witness behaviorRequirements
  where
    witness requirement =
      let (command, event) = example requirement.commandName
          history = exampleHistory requirement.source
          expected = case requirement.kind of
            LiveTransition -> Emits (event :| [])
            RequiredRejection -> Rejects $
              case requirement.source of
                PublicationErasedState -> RejectNoOutgoingEdges
                _ -> RejectNoMatchingEdge
            ReplayTransition -> error "Unexpected publication replay-only requirement"
       in LiveWitness requirement.key history command expected

exampleHistory :: PublicationVertex -> [PublicationEvent]
exampleHistory = \case
  PublicationAbsent -> []
  PublicationActive -> [created]
  PublicationArchivedState -> [created, snd (example "Archive")]
  PublicationErasedState -> [created, snd (example "Erase")]
  where
    created = snd (example "Create")

example :: Text -> (PublicationCommand, PublicationEvent)
example = \case
  "Create" -> (Create (CreateData owner actor timestamp), PublicationCreated (PublicationCreatedData owner actor timestamp))
  "Retitle" -> (Retitle (RetitleData actor timestamp), PublicationRetitled (PublicationRetitledData actor timestamp))
  "CommitRevision" ->
    ( CommitRevision (CommitRevisionData revision 1 digest blobs True actor session timestamp),
      RevisionPublished (RevisionPublishedData revision 1 digest blobs True actor session timestamp)
    )
  "SetCurrent" -> (SetCurrent (SetCurrentData revision actor timestamp), CurrentRevisionChanged (CurrentRevisionChangedData revision actor timestamp))
  "SetLabel" -> (SetLabel (SetLabelData label revision actor timestamp), RevisionLabelled (RevisionLabelledData label revision actor timestamp))
  "Withdraw" ->
    ( Withdraw (WithdrawData revision replacement actor timestamp),
      RevisionWithdrawn (RevisionWithdrawnData revision replacement actor timestamp)
    )
  "Archive" -> (Archive (ArchiveData actor timestamp), PublicationArchived (PublicationArchivedData actor timestamp))
  "Restore" -> (Restore (RestoreData actor timestamp), PublicationRestored (PublicationRestoredData actor timestamp))
  "Erase" -> (Erase (EraseData actor timestamp), PublicationErased (PublicationErasedData actor timestamp))
  "Associate" -> (Associate (AssociateData actor timestamp), PublicationAssociated (PublicationAssociatedData actor timestamp))
  "Dissociate" -> (Dissociate (DissociateData actor timestamp), PublicationDissociated (PublicationDissociatedData actor timestamp))
  unexpected -> error ("Add a conformance fixture for " <> show unexpected)
  where
    timestamp = UTCTime (fromGregorian 2026 11 25) 0
    owner = "principal-owner"
    actor = "principal-editor"
    revision = either (error . show) id (parseRevisionId "rev_01h455vb4pex5vsknk084sn02q")
    label = either (error . show) id (parseLabelId "label_01h455vb4pex5vsknk084sn02q")
    digest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    blobs = BlobDigests [digest]
    session = AgentSession (Just "session-fixture")
    replacement = ReplacementRevision Nothing
