-- | The fixture authority and outcome helpers shared by the association suites.
module AssociationFixture
  ( agent,
    owner,
    outsider,
    indexer,
    reader,
    agentToken,
    ownerToken,
    outsiderToken,
    indexerToken,
    readerToken,
    fixtureAuthority,
    outcomeCode,
    assertProblem,
    success,
    pageSuccess,
  )
where

import Data.IORef (IORef, atomicModifyIORef', readIORef)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Result (Outcome (..), Problem (..))
import Hanmoto.Publication.Identity (PublicationId)
import Hanmoto.Server.Authority qualified as Auth
import Relay.Pagination (Connection (..))
import Test.Tasty.HUnit (assertFailure, (@?=))

agent, owner, outsider, indexer, reader :: Auth.Subject
agent = Auth.AgentSubject "agent"
owner = Auth.PersonSubject "owner"
outsider = Auth.PersonSubject "outsider"

-- | A Mori service principal holding only the policy's indexer relation.
indexer = Auth.AgentSubject "indexer"

-- | An integration principal holding only the policy's event_reader relation.
reader = Auth.AgentSubject "reader"

agentToken, ownerToken, outsiderToken, indexerToken, readerToken :: Maybe Text
agentToken = Just "Bearer agent"
ownerToken = Just "Bearer owner"
outsiderToken = Just "Bearer outsider"
indexerToken = Just "Bearer indexer"
readerToken = Just "Bearer reader"

fixtureAuthority :: IORef (Map.Map PublicationId [(Auth.Subject, Auth.Relation)]) -> IORef (Map.Map Text (Set.Set Auth.Subject)) -> Auth.Authority
fixtureAuthority roles publishers =
  Auth.unavailableAuthority
    { Auth.authenticate = \case
        "agent" -> pure (Right (Auth.Principal agent (Auth.Agent (Auth.OwnedBy owner)) (Just "agent-session")))
        "owner" -> pure (Right (Auth.Principal owner Auth.Person Nothing))
        "outsider" -> pure (Right (Auth.Principal outsider Auth.Person Nothing))
        "indexer" -> pure (Right (Auth.Principal indexer (Auth.Agent Auth.Unowned) (Just "indexer-session")))
        "reader" -> pure (Right (Auth.Principal reader (Auth.Agent Auth.Unowned) (Just "reader-session")))
        _ -> pure (Left Auth.InvalidCredentials),
      Auth.verifyProof = \_ _ _ -> pure (Left Auth.InvalidCredentials),
      Auth.check = \principal permission resource -> do
        allowed <- decide principal permission resource
        pure (if allowed then Right () else Left Auth.Denied),
      Auth.checkMany = \principal pairs -> Right <$> traverse (uncurry (decide principal)) pairs,
      Auth.changeRelations = \publication _ changes -> do
        atomicModifyIORef' roles (\current -> (Map.alter (Just . apply changes . maybe [] id) publication current, ()))
        pure (Right ()),
      Auth.holdsDirectly = \principal permission publication -> Right <$> decide principal permission (Auth.ExistingPublication publication),
      Auth.changeShare = \_ _ _ -> pure (Right ()),
      Auth.checkShare = \_ _ -> pure (Right ()),
      Auth.lookup = \principal permission -> do
        publications <- Map.keys <$> readIORef roles
        allowed <- traverse (\publication -> (publication,) <$> decide principal permission (Auth.ExistingPublication publication)) publications
        pure (Right (Set.fromList [publication | (publication, True) <- allowed]))
    }
  where
    decide principal permission = \case
      Auth.NewPublication _ -> pure (permission == Auth.Create)
      Auth.DeploymentPolicy
        | permission == Auth.Index -> pure (principal.subject == indexer)
        | permission == Auth.ReadEvents -> pure (principal.subject == reader)
        | otherwise -> pure (permission == Auth.Create && principal.subject `notElem` [indexer, reader])
      Auth.Project project -> do
        allowed <- Map.findWithDefault Set.empty project <$> readIORef publishers
        pure (permission == Auth.PublishInto && Set.member principal.subject allowed)
      Auth.ExistingCollection _ -> pure False
      Auth.ExistingPublication publication -> do
        held <- Map.findWithDefault [] publication <$> readIORef roles
        let accepted = case permission of
              Auth.View -> [Auth.Owner, Auth.Manager, Auth.Editor, Auth.Commenter, Auth.Viewer]
              Auth.ViewGranted -> [Auth.Owner, Auth.Manager, Auth.Editor, Auth.Commenter, Auth.Viewer]
              Auth.ViewHistory -> [Auth.Owner, Auth.Manager, Auth.Editor]
              Auth.Publish -> [Auth.Owner, Auth.Manager, Auth.Editor]
              Auth.Manage -> [Auth.Owner, Auth.Manager]
              Auth.Erase -> [Auth.Owner]
              Auth.Own -> [Auth.Owner]
              Auth.ShareInternal -> [Auth.Owner, Auth.Manager]
              Auth.ShareExternal -> [Auth.Owner, Auth.Manager]
              _ -> []
        pure (any (\(subject, role) -> subject == principal.subject && role `elem` accepted) held)
    apply changes held = Set.toList (foldl update (Set.fromList held) changes)
    update current (Auth.PutRelation subject relation) = Set.insert (subject, relation) current
    update current (Auth.RemoveRelation subject relation) = Set.delete (subject, relation) current
    update current Auth.LinkPolicy = current
    update current (Auth.JoinCollection _) = current
    update current (Auth.LeaveCollection _) = current

outcomeCode :: Outcome a -> Text
outcomeCode = \case
  Success _ -> "ok"
  BadRequest problem -> problem.code
  Unauthenticated problem -> problem.code
  Forbidden problem -> problem.code
  NotFound problem -> problem.code
  Conflict problem -> problem.code
  LimitExceeded problem -> problem.code
  InternalFault problem -> problem.code
  Unavailable problem -> problem.code

assertProblem :: Text -> Outcome a -> IO ()
assertProblem expected outcome = outcomeCode outcome @?= expected

success :: Outcome a -> IO a
success (Success value) = pure value
success outcome = assertFailure ("expected success, got " <> Text.unpack (outcomeCode outcome))

pageSuccess :: PageOutcome a -> IO (Connection a)
pageSuccess = \case
  PageOk value -> pure value
  PageInvalid problem -> assertFailure ("expected a successful page, got " <> show problem)
  PageUnauthenticated problem -> failed problem
  PageForbidden problem -> failed problem
  PageNotFound problem -> failed problem
  PageInternal problem -> failed problem
  PageUnavailable problem -> failed problem
  where
    failed problem = assertFailure ("expected a successful page, got " <> Text.unpack problem.code <> ": " <> Text.unpack problem.detail)
