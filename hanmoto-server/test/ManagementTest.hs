module Main (main) where

import CliAcceptance (exerciseCli)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.KindID qualified as KindID
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (getCurrentTime)
import EnAcceptance (exerciseEn)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Publication
import Hanmoto.Api.Result
import Hanmoto.Client (publicationClient, serviceClient)
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Grant qualified as Grant
import Hanmoto.Publication.Manifest (defaultManifestLimits, digestText, hashBytes)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Publication.Store (rebuildPublicationProjection)
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management (Management (..), ViewGrantConfig (..))
import Hasql.Connection.Settings qualified as Settings
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Network.Wai.Handler.Warp (testWithApplication)
import Servant.Client (BaseUrl (..), ClientM, Scheme (..), mkClientEnv, runClientM)
import Servant.Health (ProbeVerdict (..))
import Servant.Types.SourceT (source)
import System.Environment (getEnv, lookupEnv)
import System.IO.Temp (withSystemTempDirectory)
import Test.Tasty (defaultMain)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main = do
  en <- lookupEnv "HANMOTO_TEST_EN_URL"
  case en of
    Just endpoint -> do
      key <- getEnv "HANMOTO_TEST_EN_KEY"
      defaultMain (testCase "standalone authority against En" (exerciseEn endpoint key))
    Nothing -> exerciseManagement

exerciseManagement :: IO ()
exerciseManagement = withHanmotoSuite $ \fixture ->
  defaultMain $
    testCase "management authorizes, publishes, and returns authority-filtered history" $
      withFreshResourceStoresSameDatabaseWithConnection fixture $ \connection ((_, StoreRunner runStore), _) ->
        withSystemTempDirectory "hanmoto-http-publications" $ \root -> do
          publication <- KindID.genKindID @"pub"
          hidden <- KindID.genKindID @"pub"
          orphan <- KindID.genKindID @"pub"
          domain <- maybe (assertFailure "bad fixture domain") pure (Grant.contentDomain "content.fixture")
          signer <- requireRight (Grant.newSigner "fixture" (Bytes.replicate 32 1))
          roles <- newIORef Map.empty
          failProvision <- newIORef True
          outage <- newIORef False
          let publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 100_000
              identityProvider token = pure $ case token of
                "agent" -> Right (Auth.Principal (Auth.AgentSubject "operator") (Auth.Agent (Just (Auth.PersonSubject "owner"))) (Just "agent-session"))
                "orphan" -> Right (Auth.Principal (Auth.AgentSubject "orphan") (Auth.Agent Nothing) (Just "orphan-session"))
                "member" -> Right (Auth.Principal (Auth.PersonSubject "member") Auth.Person Nothing)
                "owner" -> Right (Auth.Principal (Auth.PersonSubject "owner") Auth.Person Nothing)
                _ -> Left Auth.InvalidCredentials
              hasRole principal permission publication = do
                allRoles <- readIORef roles
                let subjects = principal.subject : [Auth.TeamMembers "team" | principal.subject == Auth.PersonSubject "member"]
                    accepted = case permission of
                      Auth.View -> [Auth.Owner, Auth.Manager, Auth.Editor, Auth.Commenter, Auth.Viewer]
                      Auth.ViewHistory -> [Auth.Owner, Auth.Manager, Auth.Editor]
                      Auth.Publish -> [Auth.Owner, Auth.Manager, Auth.Editor]
                      Auth.Manage -> [Auth.Owner, Auth.Manager]
                      Auth.Erase -> [Auth.Owner]
                      Auth.ShareInternal -> [Auth.Owner, Auth.Manager]
                      Auth.ShareExternal -> [Auth.Owner, Auth.Manager]
                      Auth.Create -> []
                pure (any (\(subject, role) -> subject `elem` subjects && role `elem` accepted) (Map.findWithDefault [] publication allRoles))
              authority =
                Auth.Authority
                  { authenticate = identityProvider,
                    verifyProof = \principal proof scope ->
                      pure $
                        case (principal.subject, proof) of
                          (Auth.PersonSubject "member", "member-proof")
                            | scope == Just (Auth.View, Auth.ExistingPublication publication) -> Right Auth.InScope
                            | otherwise -> Right Auth.OutsideScope
                          (Auth.PersonSubject "owner", "owner-proof") -> Right Auth.OutsideScope
                          _ -> Left Auth.InvalidCredentials,
                    check = \principal permission resource -> do
                      down <- readIORef outage
                      if down
                        then pure (Left Auth.AuthorityUnavailable)
                        else case resource of
                          Auth.NewPublication _ -> pure (Right ())
                          Auth.ExistingPublication publication -> do
                            allowed <- hasRole principal permission publication
                            pure (if allowed then Right () else Left Auth.Denied),
                    lookup = \principal permission -> do
                      publications <- Map.keys <$> readIORef roles
                      allowed <- filterIO (hasRole principal permission) publications
                      pure (Right (Set.fromList allowed)),
                    resolveSubject = \_ identifier -> pure $ case identifier of
                      "team" -> Right (Auth.TeamMembers identifier)
                      "operator" -> Right (Auth.AgentSubject identifier)
                      "owner" -> Right (Auth.PersonSubject identifier)
                      "member" -> Right (Auth.PersonSubject identifier)
                      _ -> Left Auth.Denied,
                    changeRelations = \publication _ changes -> do
                      atomicModifyIORef' roles (\current -> (Map.alter (Just . applyChanges changes . maybe [] id) publication current, ()))
                      interrupted <- readIORef failProvision
                      pure (if interrupted then Left Auth.AuthorityUnavailable else Right ()),
                    checkShare = Auth.unavailableAuthority.checkShare,
                    changeShare = Auth.unavailableAuthority.changeShare
                  }
              settings = Management authority publisher runStore "https://shell.fixture" Nothing (Just (ViewGrantConfig signer domain 600 getCurrentTime)) Nothing
          testWithApplication (mkAppWithManagement settings (pure Healthy) (pure Healthy)) $ \port -> do
            manager <- newManager defaultManagerSettings
            let environment = mkClientEnv manager (BaseUrl Http "127.0.0.1" port "")
                call :: ClientM a -> IO a
                call request = runClientM request environment >>= requireRight
                api = publicationClient (KindID.toText publication)
                hiddenApi = publicationClient (KindID.toText hidden)
                orphanApi = publicationClient (KindID.toText orphan)
                author = Just "Bearer agent"
                member = Just "Bearer member"
                owner = Just "Bearer owner"
                publishPage key contents expected = do
                  let digest = digestText (hashBytes (Lazy.fromStrict contents))
                      draft = ManifestDraft Nothing [ManifestEntry "index.html" digest (fromIntegral (Bytes.length contents)) "text/html"]
                  prepared <- call (api.prepare author Nothing key draft) >>= success
                  prepared.missing @?= [digest]
                  _ <- call (api.upload prepared.uploadId digest author Nothing key (source [UploadBytes contents])) >>= success
                  let request = PublishRequest prepared.uploadId Nothing expected True
                  result <- call (api.publish author Nothing key request) >>= success
                  call (api.publish author Nothing key request) >>= (@?= Success result)
                  pure result
            interrupted <- call (api.create author Nothing (Just "create") (PublicationDraft "Report" Nothing))
            assertProblem "authorization_unavailable" interrupted
            call (api.detail author Nothing) >>= assertProblem "publication_unavailable"
            writeIORef failProvision False
            _ <- call (api.create author Nothing (Just "create") (PublicationDraft "Report" Nothing)) >>= success
            _ <- call (hiddenApi.create author Nothing (Just "hidden") (PublicationDraft "Private" Nothing)) >>= success
            call (orphanApi.create (Just "Bearer orphan") Nothing (Just "orphan") (PublicationDraft "Orphan" Nothing)) >>= assertProblem "owner_required"
            readIORef roles >>= \grants -> assertBool "accountable owner grant" ((Auth.PersonSubject "owner", Auth.Owner) `elem` Map.findWithDefault [] publication grants)
            writeIORef failProvision True
            let grantTeam = api.setRole owner (Just "owner-proof") (Just "team") (RoleRequest "team" Viewer True)
            call grantTeam >>= assertProblem "authorization_unavailable"
            writeIORef failProvision False
            granted <- call grantTeam >>= success
            call grantTeam >>= (@?= Success granted)

            call (api.detail member (Just "forged")) >>= assertProblem "invalid_credentials"
            details <- call (api.detail member (Just "member-proof")) >>= success
            details.title @?= "Report"
            call (api.detail member Nothing) >>= (@?= Success details)
            call (hiddenApi.detail member Nothing) >>= assertProblem "permission_denied"
            call (hiddenApi.detail member (Just "member-proof")) >>= assertProblem "permission_denied"
            page <- call (serviceClient.management.list member (Just "member-proof") Nothing (Just 1)) >>= success
            map (.publication) page.items @?= [KindID.toText publication]
            page.nextCursor @?= Nothing

            first <- publishPage (Just "first") "<p>One</p>" (Just (CurrentPrecondition Nothing))
            second <- publishPage (Just "second") "<p>Two</p>" (Just (CurrentPrecondition (Just first.revision)))
            second.sequence @?= 2
            call (api.revision first.revision member (Just "member-proof")) >>= assertProblem "permission_denied"
            call (api.viewGrant first.revision member (Just "member-proof")) >>= assertProblem "permission_denied"
            call (api.history member (Just "member-proof")) >>= assertProblem "permission_denied"
            _ <- call (api.setLabel "reviewed" owner (Just "owner-proof") (Just "label") (LabelRevision first.revision)) >>= success
            labelled <- call (api.labelled "reviewed" member (Just "member-proof")) >>= success
            labelled.revision @?= first.revision
            labelled.agentSession @?= Just "agent-session"
            grantedView <- call (api.viewGrant first.revision member (Just "member-proof")) >>= success
            assertBool "grant binds the per-publication content origin" $ (Grant.publicationOrigin domain publication <> "/~g/") `Text.isPrefixOf` grantedView.url
            directView <- call (api.viewGrant first.revision member Nothing) >>= success
            assertBool "direct viewer uses the publication content origin" $ (Grant.publicationOrigin domain publication <> "/~g/") `Text.isPrefixOf` directView.url
            stale <- call (api.setCurrent owner (Just "owner-proof") (Just "rollback") (MoveCurrent first.revision (Just (CurrentPrecondition (Just first.revision)))))
            case stale of
              Conflict problem -> problem.actualCurrent @?= Just second.revision
              other -> assertFailure ("expected current conflict, got " <> show other)
            _ <- call (api.setCurrent owner (Just "owner-proof") (Just "rollback") (MoveCurrent first.revision (Just (CurrentPrecondition (Just second.revision))))) >>= success
            current <- call (api.current member (Just "member-proof")) >>= success
            current.revision @?= first.revision

            _ <- runStore (rebuildPublicationProjection publication) >>= requireRight >>= requireRight
            revisions <- call (api.history author Nothing) >>= success
            map (.agentSession) revisions @?= replicate 2 (Just "agent-session")
            call (api.erase member (Just "member-proof") (Just "forbidden-erase")) >>= assertProblem "permission_denied"
            _ <- call (api.transfer owner (Just "owner-proof") (Just "transfer") (TransferOwnership "member")) >>= success
            call (api.erase owner (Just "owner-proof") (Just "old-owner-erase")) >>= assertProblem "permission_denied"
            _ <- call (api.history member (Just "member-proof")) >>= success
            writeIORef outage True
            call (api.detail author Nothing) >>= assertProblem "authorization_unavailable"
            call (api.detail member Nothing) >>= assertProblem "authorization_unavailable"
            _ <- call (api.detail member (Just "member-proof")) >>= success
            call (api.viewGrant first.revision member (Just "member-proof")) >>= assertProblem "authorization_unavailable"
            writeIORef outage False
            exerciseCli port $ \published -> do
              identifier <- requireRight (KindID.parseText @"pub" published.publication)
              atomicModifyIORef' roles (\grants -> (Map.adjust ((Auth.AgentSubject "operator", Auth.Manager) :) identifier grants, ()))
              let cliApi = publicationClient published.publication
              _ <- call (cliApi.setLabel "reviewed" author Nothing (Just "cli-label") (LabelRevision published.revision)) >>= success
              pure ()

applyChanges :: [Auth.RelationChange] -> [(Auth.Subject, Auth.Relation)] -> [(Auth.Subject, Auth.Relation)]
applyChanges changes roles = Set.toList (foldl update (Set.fromList roles) changes)
  where
    update current (Auth.PutRelation subject relation) = Set.insert (subject, relation) current
    update current (Auth.RemoveRelation subject relation) = Set.delete (subject, relation) current

filterIO :: (a -> IO Bool) -> [a] -> IO [a]
filterIO predicate =
  foldr
    ( \item rest -> do
        allowed <- predicate item
        others <- rest
        pure (if allowed then item : others else others)
    )
    (pure [])

assertProblem :: Text -> Outcome a -> IO ()
assertProblem expected = \case
  Success _ -> assertFailure "expected a problem response"
  BadRequest problem -> problem.code @?= expected
  Unauthenticated problem -> problem.code @?= expected
  Forbidden problem -> problem.code @?= expected
  NotFound problem -> problem.code @?= expected
  Conflict problem -> problem.code @?= expected
  LimitExceeded problem -> problem.code @?= expected
  Unavailable problem -> problem.code @?= expected

success :: Outcome a -> IO a
success (Success value) = pure value
success outcome = assertProblem "test_expected_success" outcome >> assertFailure "expected success"

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure
