module Main (main) where

import CliAcceptance (exerciseCli)
import Control.Concurrent (forkIO, newEmptyMVar, putMVar, takeMVar, threadDelay)
import Control.Monad (forM_, replicateM)
import Data.Aeson (Value, decode, encode, object, withObject, (.:), (.=))
import Data.Aeson.Types (parseEither)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (sort, sortOn)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Time (getCurrentTime)
import EnAcceptance (exerciseEn, exercisePreviousSchema)
import Hanmoto.Administration.Api qualified as Admin
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication
import Hanmoto.Api.Result (Outcome (..), Problem (..))
import Hanmoto.Client (collectionClient, publicationClient, serviceClient)
import Hanmoto.Collection.Api qualified as C
import Hanmoto.Collection.Handler (recoverCollectionDeletes)
import Hanmoto.Collection.Store qualified as Collections
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Analytics (policyAuthorization, policyReaderToken)
import Hanmoto.Publication.Grant qualified as Grant
import Hanmoto.Publication.Manifest (defaultManifestLimits, digestText, hashBytes)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Publication.Storage.Publish qualified as Storage
import Hanmoto.Publication.Store (rebuildPublicationProjection)
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.CollectionJournal qualified as CJ
import Hanmoto.Server.Management (AssociationLookup (..), Management (..), ViewGrantConfig (..), recoverMembershipIntents, subjectText)
import Hanmoto.Server.Mori (unavailableMori)
import Hanmoto.Server.RoleJournal qualified as Roles
import Hanmoto.Session.Api qualified as Session
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (preparable)
import Hasql.Transaction qualified as Tx
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Kiroku.Store.Transaction (runTransaction)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (hAuthorization, status200, status304, status400, status401, status403, status404)
import Network.Wai.Handler.Warp (testWithApplication)
import Relay.Pagination (Connection (..), Direction (..), Edge (..), PageInfo (..), PageRequest (..))
import Relay.Pagination.Conformance (checkConformance, conformancePassed, defaultConformanceConfig, renderConformanceReport)
import Relay.Pagination.Hasql (KeyColumn (..), SortDirection (..), SortSpec (..), mintCursor, mkConnection, textKey)
import Relay.Pagination.Servant (RelayPageError (..), backwardPage, forwardPage, noPageArgs)
import Servant.Client (BaseUrl (..), ClientM, Scheme (..), mkClientEnv, runClientM)
import Servant.Health (ProbeVerdict (..))
import Servant.Types.SourceT (source)
import System.Environment (getEnv, lookupEnv)
import System.IO.Temp (withSystemTempDirectory)
import System.Timeout (timeout)
import Test.Tasty (defaultMain)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main = do
  en <- lookupEnv "HANMOTO_TEST_EN_URL"
  case en of
    Just endpoint -> do
      key <- getEnv "HANMOTO_TEST_EN_KEY"
      previous <- lookupEnv "HANMOTO_TEST_EN_PREVIOUS_SCHEMA"
      if previous == Just "1"
        then defaultMain (testCase "collections fail closed on the previous schema" (exercisePreviousSchema endpoint key))
        else defaultMain (testCase "standalone authority against En" (exerciseEn endpoint key))
    Nothing -> exerciseManagement

exerciseManagement :: IO ()
exerciseManagement = withHanmotoSuite $ \fixture ->
  defaultMain $
    testCase "management authorizes, publishes, and returns authority-filtered history" $
      withFreshResourceStoresSameDatabaseWithConnection fixture $ \connection ((_, StoreRunner runStore), _) ->
        withSystemTempDirectory "hanmoto-http-publications" $ \root -> do
          let exampleViewer = Auth.PersonSubject "user_example"
          decode "{\"tag\":\"PutRelation\",\"contents\":[{\"tag\":\"PersonSubject\",\"contents\":\"user_example\"},\"Viewer\"]}" @?= Just (Auth.PutRelation exampleViewer Auth.Viewer)
          decode "{\"tag\":\"RemoveRelation\",\"contents\":[{\"tag\":\"PersonSubject\",\"contents\":\"user_example\"},\"Viewer\"]}" @?= Just (Auth.RemoveRelation exampleViewer Auth.Viewer)
          decode "{\"tag\":\"LinkPolicy\"}" @?= Just Auth.LinkPolicy
          example <- KindID.genKindID @"col"
          forM_ [Auth.JoinCollection example, Auth.LeaveCollection example] $ \change -> decode (encode change) @?= Just change
          publication <- KindID.genKindID @"pub"
          hidden <- KindID.genKindID @"pub"
          orphan <- KindID.genKindID @"pub"
          domain <- maybe (assertFailure "bad fixture domain") pure (Grant.contentDomain "content.fixture")
          signer <- requireRight (Grant.newSigner "fixture" (Bytes.replicate 32 1))
          readerToken <- maybe (assertFailure "invalid fixture policy credential") pure (policyReaderToken (Text.replicate 43 "A"))
          roles <- newIORef Map.empty
          collectionRoles <- newIORef Map.empty
          memberships <- newIORef Map.empty
          readsOfHolders <- newIORef (0 :: Int)
          failClear <- newIORef False
          failProvision <- newIORef True
          directMembers <- newIORef Set.empty
          teamMembers <- newIORef Set.empty
          outage <- newIORef False
          associationOutage <- newIORef False
          let publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 100_000
              identityProvider token = pure $ case token of
                "agent" -> Right (Auth.Principal (Auth.AgentSubject "operator") (Auth.Agent (Auth.OwnedBy (Auth.PersonSubject "owner"))) (Just "agent-session"))
                "orphan" -> Right (Auth.Principal (Auth.AgentSubject "orphan") (Auth.Agent Auth.Unowned) (Just "orphan-session"))
                -- The same agent while its ownership source is unreachable.
                "unreachable" -> Right (Auth.Principal (Auth.AgentSubject "operator") (Auth.Agent Auth.OwnerUnavailable) (Just "agent-session"))
                "member" -> Right (Auth.Principal (Auth.PersonSubject "member") Auth.Person Nothing)
                "administrator" -> Right (Auth.Principal (Auth.PersonSubject "administrator") Auth.Person Nothing)
                "owner" -> Right (Auth.Principal (Auth.PersonSubject "owner") Auth.Person Nothing)
                _ -> Left Auth.InvalidCredentials
              granted principal permission assignments =
                let subjects = principal.subject : [Auth.TeamMembers "team" | principal.subject == Auth.PersonSubject "member"]
                    accepted = case permission of
                      Auth.View -> [Auth.Owner, Auth.Manager, Auth.Editor, Auth.Commenter, Auth.Viewer]
                      Auth.ViewGranted -> [Auth.Owner, Auth.Manager, Auth.Editor, Auth.Commenter, Auth.Viewer]
                      Auth.ViewHistory -> [Auth.Owner, Auth.Manager, Auth.Editor]
                      Auth.Publish -> [Auth.Owner, Auth.Manager, Auth.Editor]
                      Auth.Own -> [Auth.Owner]
                      Auth.Manage -> [Auth.Owner, Auth.Manager]
                      Auth.Erase -> [Auth.Owner]
                      Auth.ShareInternal -> [Auth.Owner, Auth.Manager]
                      Auth.ShareExternal -> [Auth.Owner, Auth.Manager]
                      Auth.Contribute -> [Auth.Owner, Auth.Manager, Auth.Editor]
                      Auth.Create -> []
                      Auth.Administer -> []
                      Auth.PublishInto -> []
                      Auth.Index -> []
                      Auth.ReadEvents -> []
                      Auth.Enroll -> []
                 in any (\(subject, role) -> elem subject subjects && elem role accepted) assignments
              hasRole principal permission target = do
                local <- Map.findWithDefault [] target <$> readIORef roles
                parent <- Map.lookup target <$> readIORef memberships
                collections <- readIORef collectionRoles
                let inherited = maybe [] (\c -> Map.findWithDefault [] c collections) parent
                pure (granted principal permission local || (notElem permission [Auth.Own, Auth.Erase] && granted principal permission inherited))
              collectionRole principal permission target =
                granted principal permission . Map.findWithDefault [] target <$> readIORef collectionRoles
              effectiveCollection principal permission target = do
                direct <- collectionRole principal permission target
                exists <- Map.member target <$> readIORef collectionRoles
                pure (direct || (exists && isAdmin principal && elem permission [Auth.View, Auth.Manage, Auth.Erase, Auth.Contribute]))
              interruptedResult :: a -> IO (Either Auth.AuthorityFailure a)
              interruptedResult result = do
                interrupted <- readIORef failProvision
                pure (if interrupted then Left Auth.AuthorityUnavailable else Right result)
              updateMembership target current = \case
                Auth.JoinCollection collection -> Map.insert target collection current
                Auth.LeaveCollection collection | Map.lookup target current == Just collection -> Map.delete target current
                _ -> current
              isAdmin principal = principal.subject == Auth.PersonSubject "administrator"
              onPolicy principal permission = permission == Auth.Create || (permission `elem` [Auth.Administer, Auth.Enroll] && isAdmin principal)
              whenReachable :: IO a -> IO (Either Auth.AuthorityFailure a)
              whenReachable action = do
                down <- readIORef outage
                if down then pure (Left Auth.AuthorityUnavailable) else Right <$> action
              effectiveRole principal permission target = do
                direct <- hasRole principal permission target
                pure (direct || (isAdmin principal && permission `elem` [Auth.View, Auth.ViewHistory, Auth.Manage, Auth.Erase, Auth.ShareInternal, Auth.ShareExternal]))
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
                          Auth.DeploymentPolicy -> pure (if onPolicy principal permission then Right () else Left Auth.Denied)
                          Auth.ExistingCollection target -> do
                            allowed <- effectiveCollection principal permission target
                            pure (if allowed then Right () else Left Auth.Denied)
                          Auth.Project _ -> pure (Left Auth.Denied)
                          Auth.ExistingPublication publication -> do
                            allowed <- effectiveRole principal permission publication
                            pure (if allowed then Right () else Left Auth.Denied),
                    checkMany = \principal pairs -> do
                      down <- readIORef outage
                      if down
                        then pure (Left Auth.AuthorityUnavailable)
                        else
                          Right
                            <$> traverse
                              ( \(p, r) -> case r of
                                  Auth.NewPublication _ -> pure (p == Auth.Create)
                                  Auth.DeploymentPolicy -> pure (onPolicy principal p)
                                  Auth.ExistingCollection target -> effectiveCollection principal p target
                                  Auth.Project _ -> pure False
                                  Auth.ExistingPublication target -> effectiveRole principal p target
                              )
                              pairs,
                    lookup = \principal permission -> do
                      publications <- Map.keys <$> readIORef roles
                      allowed <- filterIO (effectiveRole principal permission) publications
                      pure (Right (Set.fromList allowed)),
                    resolveSubject = \_ identifier -> pure $ case identifier of
                      "team" -> Right (Auth.TeamMembers identifier)
                      "operator" -> Right (Auth.AgentSubject identifier)
                      "owner" -> Right (Auth.PersonSubject identifier)
                      "member" -> Right (Auth.PersonSubject identifier)
                      value | "viewer-fixture-" `Text.isPrefixOf` value -> Right (Auth.PersonSubject value)
                      _ -> Left Auth.Denied,
                    changeRelations = \publication _ changes -> do
                      atomicModifyIORef' roles (\current -> (Map.alter (Just . applyChanges changes . maybe [] id) publication current, ()))
                      atomicModifyIORef' memberships (\current -> (foldl (updateMembership publication) current changes, ()))
                      interruptedResult (),
                    holdsDirectlyOn = \principal permission -> \case
                      Auth.ExistingPublication target -> Right <$> hasRole principal permission target
                      Auth.ExistingCollection target -> Right <$> collectionRole principal permission target
                      _ -> pure (Right True),
                    holdsDirectly = \principal permission target -> Right <$> hasRole principal permission target,
                    readAdministrators = \page -> pure (Right (Right (rolePage page [Auth.PersonSubject "administrator"]))),
                    readRoles = \target relation page -> do
                      available <- Map.findWithDefault [] target <$> readIORef roles
                      pure (Right (Right (rolePage page [subject | (subject, role) <- available, role == relation]))),
                    lookupCollections = \principal permission -> do
                      keys <- Map.keys <$> readIORef collectionRoles
                      Right . Set.fromList <$> filterIO (effectiveCollection principal permission) keys,
                    changeCollectionRelations = \target _ changes -> do
                      atomicModifyIORef' collectionRoles (\current -> (Map.alter (Just . applyChanges changes . maybe [] id) target current, ()))
                      interruptedResult (),
                    readCollectionRoles = \target relation page -> do
                      atomicModifyIORef' readsOfHolders (\n -> (n + 1, ()))
                      available <- Map.findWithDefault [] target <$> readIORef collectionRoles
                      pure (Right (Right (rolePage page [subject | (subject, role) <- available, role == relation]))),
                    releaseCollectionMembers = \target -> do
                      released <- atomicModifyIORef' memberships $ \current ->
                        let keys = take 100 (Map.keys (Map.filter (== target) current))
                         in (foldr Map.delete current keys, keys)
                      interruptedResult released,
                    clearCollection = \target -> do
                      atomicModifyIORef' collectionRoles (\current -> (Map.delete target current, ()))
                      failedClear <- readIORef failClear
                      if failedClear then pure (Left Auth.AuthorityUnavailable) else interruptedResult (),
                    linkPolicies = Auth.unavailableAuthority.linkPolicies,
                    checkShare = Auth.unavailableAuthority.checkShare,
                    changeShare = Auth.unavailableAuthority.changeShare,
                    readMemberAccess = \subjects -> whenReachable $ do
                      direct <- readIORef directMembers
                      team <- readIORef teamMembers
                      pure [Auth.MemberAccess (isDirect || viaTeam) isDirect viaTeam | subject <- subjects, let isDirect = Set.member subject direct, let viaTeam = Set.member subject team],
                    enrollMembers = \subjects ->
                      whenReachable $
                        atomicModifyIORef' directMembers (\current -> (Set.union (Set.fromList subjects) current, ()))
                  }
              reference = "mori://fixture/project/publications/report"
              association identifier = do
                down <- readIORef associationOutage
                pure $
                  if down
                    then AssociationUnavailable
                    else
                      if identifier == publication
                        then Associated reference
                        else AssociationMissing
              settings = Management authority publisher runStore "https://shell.fixture" Nothing (Just (ViewGrantConfig (pure signer) domain 600 getCurrentTime)) Nothing association [] unavailableMori (Just readerToken)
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
                administrator = Just "Bearer administrator"
                publishPage key contents expected = do
                  let digest = digestText (hashBytes (Lazy.fromStrict contents))
                      draft = ManifestDraft Nothing [ManifestEntry "index.html" digest (fromIntegral (Bytes.length contents)) "text/html"]
                  prepared <- call (api.prepare author Nothing key draft) >>= success
                  prepared.missing @?= [digest]
                  _ <- call (api.upload prepared.uploadId digest author Nothing key (source [UploadBytes contents])) >>= success
                  let request = PublishRequest prepared.uploadId Nothing expected True Nothing
                  result <- call (api.publish author Nothing key request) >>= success
                  call (api.publish author Nothing key request) >>= (@?= Success result)
                  pure result
            interrupted <- call (api.create author Nothing (Just "create") (PublicationDraft "Report" Nothing Nothing))
            assertProblem "authorization_unavailable" interrupted
            call (api.detail author Nothing) >>= assertProblem "publication_unavailable"
            writeIORef failProvision False
            _ <- call (api.create author Nothing (Just "create") (PublicationDraft "Report" Nothing Nothing)) >>= success
            _ <- call (hiddenApi.create author Nothing (Just "hidden") (PublicationDraft "Private" Nothing Nothing)) >>= success
            call (orphanApi.create (Just "Bearer orphan") Nothing (Just "orphan") (PublicationDraft "Orphan" Nothing Nothing)) >>= assertProblem "owner_required"
            -- An unreachable ownership source fails only creation; the agent still reads.
            call (orphanApi.create (Just "Bearer unreachable") Nothing (Just "unreachable") (PublicationDraft "Unreachable" Nothing Nothing)) >>= assertProblem "authorization_unavailable"
            _ <- call (api.detail (Just "Bearer unreachable") Nothing) >>= success
            readIORef roles >>= \grants -> assertBool "accountable owner grant" ((Auth.PersonSubject "owner", Auth.Owner) `elem` Map.findWithDefault [] publication grants)
            writeIORef failProvision True
            let grantTeam = api.setRole owner (Just "owner-proof") (Just "team") (RoleRequest "team" Viewer True)
            call grantTeam >>= assertProblem "authorization_unavailable"
            writeIORef failProvision False
            granted <- call grantTeam >>= success
            call grantTeam >>= (@?= Success granted)

            let preference subject target key enabled = call (target.analytics subject Nothing (Just key) (PublicationAnalytics enabled))
                readPolicy target auth expected = do
                  request <- Http.parseRequest ("http://127.0.0.1:" <> show port <> "/internal/publications/" <> Text.unpack target <> "/analytics")
                  response <- Http.httpLbs request {Http.requestHeaders = [(hAuthorization, token) | Just token <- [auth]]} manager
                  Http.responseStatus response @?= expected
                  lookup "Cache-Control" (Http.responseHeaders response) @?= Just "no-store"
                  pure (decode @Value (Http.responseBody response))
                policy target = readPolicy (KindID.toText target) (Just (policyAuthorization readerToken))
                duration body = do
                  value <- maybe (assertFailure "expected policy JSON") pure body
                  micros <- requireRight (parseEither (withObject "policy" (.: "enabledForMicros")) value :: Either String Int64)
                  assertBool "confirmed enable has a positive duration" (micros > 0)
                  pure micros
                analyticsHistory target = call (target.activity owner Nothing noPageArgs [ActivityKindParam "analytics_changed"]) >>= pageSuccess
            _ <- readPolicy (KindID.toText publication) Nothing status401
            _ <- readPolicy "invalid" (Just "Bearer wrong") status401
            _ <- policy orphan status404
            policy publication status200 >>= (@?= Just (object ["analyticsEnabled" .= True, "enabledForMicros" .= (Nothing :: Maybe Int64)]))
            call (api.detail owner Nothing) >>= success >>= ((@?= True) . (.analyticsEnabled))
            preference member api "denied" False >>= assertProblem "permission_denied"
            call (api.detail owner Nothing) >>= success >>= ((@?= True) . (.analyticsEnabled))
            analyticsHistory api >>= ((@?= []) . (.edges))
            preference owner api "opt-out" False >>= (@?= Success (PublicationAnalytics False))
            call (api.detail owner Nothing) >>= success >>= ((@?= False) . (.analyticsEnabled))
            preference owner api "opt-in" True >>= (@?= Success (PublicationAnalytics True))
            call (api.detail owner Nothing) >>= success >>= ((@?= True) . (.analyticsEnabled))
            confirmed <- policy publication status200 >>= duration
            preference owner api "opt-out" False >>= (@?= Success (PublicationAnalytics False))
            call (api.detail owner Nothing) >>= success >>= ((@?= True) . (.analyticsEnabled))
            preference owner api "opt-out" True >>= assertProblem "operation_key_conflict"
            call (api.retitle owner Nothing (Just "opt-out") (PublicationDraft "Receipt conflict" Nothing Nothing)) >>= assertProblem "operation_key_conflict"
            preference owner api "opt-in-again" True >>= (@?= Success (PublicationAnalytics True))
            afterNoOp <- policy publication status200 >>= duration
            assertBool "a no-op preserves the enable cutoff" (afterNoOp >= confirmed)
            history <- analyticsHistory api
            map (\edge -> (edge.node.actor, edge.node.administrative, edge.node.analyticsEnabled)) history.edges
              @?= [("owner", False, Just True), ("owner", False, Just False)]
            preference administrator hiddenApi "admin-opt-out" False >>= (@?= Success (PublicationAnalytics False))
            adminHistory <- analyticsHistory hiddenApi
            map (\edge -> (edge.node.actor, edge.node.administrative, edge.node.analyticsEnabled)) adminHistory.edges
              @?= [("administrator", True, Just False)]
            archivedCheck <- call (hiddenApi.archive owner Nothing (Just "archive-analytics-fixture")) >>= success
            assertBool "publication archived before testing management lifecycle" archivedCheck.changed
            preference owner hiddenApi "archived-opt-in" True >>= (@?= Success (PublicationAnalytics True))
            _ <- call (hiddenApi.erase owner Nothing (Just "erase-analytics-fixture")) >>= success
            _ <- policy hidden status404
            call (hiddenApi.activity owner Nothing noPageArgs [ActivityKindParam "analytics_changed"]) >>= \case
              PageNotFound _ -> pure ()
              _ -> assertFailure "erased analytics history is inaccessible"

            call (api.detail member (Just "forged")) >>= assertProblem "invalid_credentials"
            details <- call (api.detail member (Just "member-proof")) >>= success
            details.summary.title @?= "Report"
            details.capabilities @?= ["view"]
            call (api.activity member Nothing noPageArgs []) >>= \case
              PageForbidden problem -> problem.code @?= "permission_denied"
              _ -> assertFailure "Expected activity feed denial"
            ownerDetails <- call (api.detail owner Nothing) >>= success
            assertBool "owner can erase" ("erase" `elem` ownerDetails.capabilities)
            session <- call (serviceClient.session.current owner Nothing) >>= success
            session.capabilities @?= ["create_publication", "create_collection"]
            call (api.detail member Nothing) >>= (@?= Success details)
            call (hiddenApi.detail member Nothing) >>= assertProblem "permission_denied"
            call (hiddenApi.detail member (Just "member-proof")) >>= assertProblem "permission_denied"
            let list token proof status = call (serviceClient.management.list token proof (forwardPage 1 Nothing) status Nothing Nothing Nothing) >>= pageSuccess
            page <- list member (Just "member-proof") Nothing
            map (\edge -> edge.node.publication) page.edges @?= [KindID.toText publication]
            page.pageInfo.hasNextPage @?= False
            _ <- call (api.archive owner Nothing (Just "test-archive")) >>= success
            active <- list owner Nothing Nothing
            assertBool "active listing excludes the archived publication" (KindID.toText publication `notElem` map (\edge -> edge.node.publication) active.edges)
            archived <- list owner Nothing (Just StatusArchived)
            map (\edge -> edge.node.publication) archived.edges @?= [KindID.toText publication]
            invisible <- list member Nothing (Just StatusArchived)
            invisible.edges @?= []
            call (api.detail member Nothing) >>= assertProblem "permission_denied"
            _ <- call (api.restore owner Nothing (Just "test-restore")) >>= success

            let viewers = ["viewer-fixture-" <> Text.pack (show index) | index <- [1 :: Int .. 25]]
                viewerList who page = call (api.listRoles ViewerRole who Nothing page)
            forM_ viewers $ \viewer ->
              call (api.setRole owner Nothing (Just ("grant:" <> viewer)) (RoleRequest viewer Viewer True)) >>= success
            let fetch request =
                  let page = case request.direction of
                        Forward -> forwardPage request.pageSize request.cursor
                        Backward -> backwardPage request.pageSize request.cursor
                   in fmap (.subject) <$> (viewerList owner page >>= pageSuccess)
            report <- checkConformance (defaultConformanceConfig 10) id fetch (sort ("team" : viewers))
            assertBool (Text.unpack (renderConformanceReport report)) (conformancePassed report)
            roleActivity <- call (api.activity owner Nothing (forwardPage 100 Nothing) [ActivityKindParam "role_changed"]) >>= pageSuccess
            length roleActivity.edges @?= 26
            assertBool "role changes retain a public role mapping" $
              any (\edge -> edge.node.roleChanges == Just [RoleChangeView "team" "viewer" True]) roleActivity.edges
            ownerPage <- call (api.listRoles OwnerRole owner Nothing noPageArgs) >>= pageSuccess
            map (.node) ownerPage.edges @?= [RoleAssignment "owner" PersonKind OwnerRole]
            viewerList member noPageArgs >>= \case
              PageForbidden problem -> problem.code @?= "permission_denied"
              _ -> assertFailure "Expected role listing denial"
            viewerList Nothing noPageArgs >>= \case
              PageUnauthenticated problem -> problem.code @?= "invalid_credentials"
              _ -> assertFailure "Expected bearer challenge on role listing"
            case viewers of
              viewer : _ -> do
                _ <- call (api.setRole owner Nothing (Just "remove-viewer") (RoleRequest viewer Viewer False)) >>= success
                remaining <- viewerList owner (forwardPage 100 Nothing) >>= pageSuccess
                assertBool "listed subject can be revoked" (viewer `notElem` map (\edge -> edge.node.subject) remaining.edges)
              [] -> assertFailure "Missing viewer fixture"

            first <- publishPage (Just "first") (encodeUtf8 "<p>🧭 <span hidden>secret</span>Serving   HTML tail</p>") (Just (CurrentPrecondition Nothing))
            second <- publishPage (Just "second") "<p>Two Serving HTML end</p>" (Just (CurrentPrecondition (Just first.revision)))
            let thumbnailPath identifier = "/v1/publications/" <> KindID.toText publication <> "/revisions/" <> identifier <> "/thumbnail"
                getApi relative bearer extras = do
                  request <- Http.parseRequest ("http://127.0.0.1:" <> show port <> Text.unpack relative)
                  Http.httpLbs
                    request
                      { Http.requestHeaders = [(hAuthorization, encodeUtf8 token) | Just token <- [bearer]] <> extras
                      }
                    manager
                getThumbnail identifier = getApi (thumbnailPath identifier)
                thumbnailProblem code status response = do
                  Http.responseStatus response @?= status
                  payload <- maybe (assertFailure "Expected a problem document") pure (decode @Value (Http.responseBody response))
                  parseEither (withObject "problem" (.: "code")) payload @?= (Right code :: Either String Text)
                picture = Bytes.pack [82, 73, 70, 70, 26, 0, 0, 0, 87, 69, 66, 80, 86, 80, 56, 76, 14, 0, 0, 0, 47, 127, 199, 43, 1, 7, 16, 17, 253, 15, 68, 68, 255, 3]
            pendingPicture <- getThumbnail second.revision owner []
            thumbnailProblem "thumbnail_unavailable" status404 pendingPicture
            let savePicture nonce = do
                  claim <-
                    (requireRight =<< (requireRight =<< runStore (Storage.claimThumbnail publisher nonce)))
                      >>= maybe (assertFailure "Expected pending thumbnail") pure
                  (requireRight =<< (requireRight =<< runStore (Storage.storeThumbnail publisher claim picture))) >>= (@?= True)
            savePicture "newest"
            savePicture "previous"
            thumbnailResponse <- getThumbnail second.revision owner [("Accept", "image/webp")]
            Http.responseStatus thumbnailResponse @?= status200
            Http.responseBody thumbnailResponse @?= Lazy.fromStrict picture
            lookup "Content-Type" (Http.responseHeaders thumbnailResponse) @?= Just "image/webp"
            let cache response = [value | (name, value) <- Http.responseHeaders response, name == "Cache-Control"]
            cache thumbnailResponse @?= ["private, no-cache"]
            tag <- maybe (assertFailure "Missing thumbnail ETag") pure (lookup "ETag" (Http.responseHeaders thumbnailResponse))
            cachedPicture <- getThumbnail second.revision owner [("If-None-Match", "\"other\", W/" <> tag)]
            Http.responseStatus cachedPicture @?= status304
            Http.responseBody cachedPicture @?= ""
            cache cachedPicture @?= ["private, no-cache"]
            getThumbnail second.revision Nothing [] >>= thumbnailProblem "invalid_credentials" status401
            beforePictures <- call (api.activity owner Nothing noPageArgs [ActivityKindParam "view_granted"])
            getThumbnail second.revision administrator [] >>= thumbnailProblem "thumbnail_unavailable" status404
            afterPictures <- call (api.activity owner Nothing noPageArgs [ActivityKindParam "view_granted"])
            afterPictures @?= beforePictures
            getThumbnail second.revision member [] >>= ((@?= status200) . Http.responseStatus)
            getThumbnail first.revision member [] >>= thumbnailProblem "permission_denied" status403
            unrelated <- getApi ("/v1/publications/" <> KindID.toText publication) owner []
            cache unrelated @?= ["private, no-store"]
            adminSession <- call (serviceClient.session.current administrator Nothing) >>= success
            assertBool "deployment capability is present" ("administer" `elem` adminSession.capabilities)
            call (serviceClient.administration.publications owner Nothing noPageArgs Nothing Nothing Nothing) >>= \case
              PageForbidden problem -> problem.code @?= "permission_denied"
              _ -> assertFailure "Expected deployment listing denial"
            allAdmin <- call (serviceClient.administration.administrators administrator Nothing noPageArgs) >>= pageSuccess
            map (.node) allAdmin.edges @?= [Admin.AdministratorView "administrator" "person"]
            [newMember, directMember, teamMember, unknownPerson] <- replicateM 4 (KindID.toText <$> KindID.genKindID @"user")
            let enrollAs who ids = call (serviceClient.administration.enroll who Nothing (Admin.EnrollmentRequest ids))
                accessAs who identifier = call (serviceClient.administration.memberAccess identifier who Nothing)
                accessOf identifier = accessAs administrator identifier >>= success
                outcomes = map (\entry -> (entry.subject, entry.outcome)) . (.results)
                deniedEnrollment :: Outcome a -> IO ()
                deniedEnrollment = \case
                  Forbidden problem -> do
                    problem.code @?= "permission_denied"
                    assertBool "the refusal names the grant" ("enroller" `Text.isInfixOf` problem.detail)
                  _ -> assertFailure "Expected enrollment to be refused"
            writeIORef directMembers (Set.singleton (Auth.PersonSubject directMember))
            writeIORef teamMembers (Set.singleton (Auth.PersonSubject teamMember))
            forM_ [owner, member] $ \who -> do
              enrollAs who [newMember] >>= deniedEnrollment
              accessAs who directMember >>= deniedEnrollment
              -- A refused caller learns nothing about the form of an ID.
              enrollAs who [] >>= deniedEnrollment
              accessAs who "not-a-user" >>= deniedEnrollment
            readIORef directMembers >>= (@?= Set.singleton (Auth.PersonSubject directMember))
            accessOf directMember >>= (@?= Admin.MemberAccessView directMember True True False)
            accessOf teamMember >>= (@?= Admin.MemberAccessView teamMember True False True)
            accessOf unknownPerson >>= (@?= Admin.MemberAccessView unknownPerson False False False)
            accessAs administrator "not-a-user" >>= assertProblem "member"
            mixed <- enrollAs administrator [newMember, directMember, teamMember, "not-a-user", newMember] >>= success
            outcomes mixed @?= [(newMember, Admin.Enrolled), (directMember, Admin.AlreadyMember), (teamMember, Admin.Enrolled), ("not-a-user", Admin.InvalidSubject)]
            repeated <- enrollAs administrator [newMember, directMember, teamMember] >>= success
            outcomes repeated @?= map (,Admin.AlreadyMember) [newMember, directMember, teamMember]
            readIORef directMembers >>= (@?= Set.fromList (map Auth.PersonSubject [newMember, directMember, teamMember]))
            accessOf teamMember >>= (@?= Admin.MemberAccessView teamMember True True True)
            others <- enrollAs administrator ["agent:" <> newMember, "team:reviewers"] >>= success
            map (.outcome) others.results @?= [Admin.InvalidSubject, Admin.InvalidSubject]
            enrollAs administrator [] >>= assertProblem "member"
            enrollAs administrator (replicate 101 newMember) >>= assertProblem "member"
            writeIORef outage True
            enrollAs administrator [unknownPerson] >>= assertProblem "authorization_unavailable"
            accessAs administrator directMember >>= assertProblem "authorization_unavailable"
            writeIORef outage False
            accessOf unknownPerson >>= (@?= Admin.MemberAccessView unknownPerson False False False)
            detailsForAdmin <- call (api.detail administrator Nothing) >>= success
            assertBool "policy admin can manage but cannot publish" ("manage" `elem` detailsForAdmin.capabilities && "publish" `notElem` detailsForAdmin.capabilities)
            _ <- call (api.viewGrant first.revision administrator Nothing) >>= success
            _ <- call (api.archive administrator Nothing (Just "admin-archive")) >>= success
            _ <- call (api.restore administrator Nothing (Just "admin-restore")) >>= success
            audits <- call (api.activity owner Nothing (forwardPage 100 Nothing) [ActivityKindParam "archived", ActivityKindParam "view_granted"]) >>= pageSuccess
            map (\edge -> edge.node.administrative) audits.edges @?= [True, True, False]
            second.sequence @?= 2
            let sourceRequest = api.discussionSource owner Nothing reference
                firstToken = "sha256:" <> first.digest
                secondToken = "sha256:" <> second.digest
            latest <- call (sourceRequest Nothing Nothing) >>= success
            latest.revision @?= DiscussionRevision second.sequence secondToken
            latest.title @?= "Report"
            latest.canonicalText @?= "Two Serving HTML end"
            latest.isCurrent @?= True
            pinned <- call (sourceRequest (Just first.sequence) (Just firstToken)) >>= success
            pinned.revision @?= DiscussionRevision first.sequence firstToken
            pinned.canonicalRef @?= latest.canonicalRef
            pinned.canonicalText @?= "🧭 Serving HTML tail"
            pinned.deepLink @?= first.viewerUrl
            pinned.isCurrent @?= False
            call (sourceRequest (Just first.sequence) (Just secondToken)) >>= assertProblem "revision_digest_mismatch"
            call (sourceRequest (Just 999) Nothing) >>= assertProblem "revision_unavailable"
            call (api.discussionSource owner Nothing (reference <> "-other") Nothing Nothing) >>= assertProblem "reference_unresolved"
            call (hiddenApi.discussionSource owner Nothing reference Nothing Nothing) >>= assertProblem "reference_unresolved"
            call (api.discussionSource member (Just "member-proof") reference (Just first.sequence) Nothing) >>= assertProblem "reference_unresolved"
            call (api.discussionSource member (Just "member-proof") reference (Just 999) Nothing) >>= assertProblem "reference_unresolved"
            call (api.discussionSource Nothing Nothing reference Nothing Nothing) >>= assertProblem "invalid_credentials"
            let quote = PassageQuote "Serving HTML" (Just "🧭 ") (Just " tail")
                originalPosition = PassagePosition 2 14
                selectorAt = PassageSelector pinned.canonicalTextVersion
                selector = selectorAt originalPosition quote Nothing
                captureWith = PassageCapture pinned.revision
                capture = captureWith selector
                validate = api.validatePassage owner Nothing reference
            attachment <- call (validate capture) >>= success
            attachment @?= ValidatedPassage reference pinned.revision selector (PassageSnapshot "Report" "Serving HTML" "🧭 " " tail")
            call (validate (captureWith (selectorAt (PassagePosition 3 15) quote Nothing))) >>= assertProblem "selector_revision_mismatch"
            call (validate (captureWith (selectorAt originalPosition (PassageQuote "Serving HTML" (Just "🧭 ") (Just " wrong")) Nothing))) >>= assertProblem "selector_revision_mismatch"
            call (validate (captureWith (PassageSelector "unknown" originalPosition quote Nothing))) >>= assertProblem "selector_malformed"
            call (validate (captureWith (selectorAt originalPosition quote (Just "unsupported")))) >>= assertProblem "selector_unsupported"
            call (validate (PassageCapture (DiscussionRevision first.sequence secondToken) selector)) >>= assertProblem "selector_revision_mismatch"
            call (api.validatePassage Nothing Nothing reference capture) >>= assertProblem "invalid_credentials"
            call (api.resolvePassage Nothing Nothing reference attachment) >>= assertProblem "invalid_credentials"
            let resolveAsOwner = api.resolvePassage owner Nothing reference attachment
            moved <- call resolveAsOwner >>= success
            moved @?= PassageResolution attachment latest.revision Relocated (Just (PassagePosition 4 16)) Nothing Quote
            writeIORef associationOutage True
            call (sourceRequest Nothing Nothing) >>= assertProblem "reference_unavailable"
            writeIORef associationOutage False
            call (api.revision first.revision member (Just "member-proof")) >>= assertProblem "permission_denied"
            call (api.viewGrant first.revision member (Just "member-proof")) >>= assertProblem "permission_denied"
            call (api.history member (Just "member-proof") noPageArgs Nothing) >>= \case
              PageForbidden problem -> problem.code @?= "permission_denied"
              _ -> assertFailure "Expected history denial"
            _ <- call (api.setLabel "reviewed" owner (Just "owner-proof") (Just "label") (LabelRevision first.revision)) >>= success
            labelled <- call (api.labelled "reviewed" member (Just "member-proof")) >>= success
            labelled.revision @?= first.revision
            labelled.agentSession @?= Just "agent-session"
            grantedView <- call (api.viewGrant first.revision member (Just "member-proof")) >>= success
            assertBool "grant binds the per-publication content origin" $ (Grant.publicationOrigin domain publication <> "/~g/") `Text.isPrefixOf` grantedView.url
            directView <- call (api.viewGrant first.revision member Nothing) >>= success
            assertBool "direct viewer uses the publication content origin" $ (Grant.publicationOrigin domain publication <> "/~g/") `Text.isPrefixOf` directView.url
            let memberSource = api.discussionSource member (Just "member-proof") reference
            _ <- call (memberSource Nothing Nothing) >>= success
            _ <- call (api.setRole owner Nothing (Just "revoke-team") (RoleRequest "team" Viewer False)) >>= success
            call (memberSource Nothing Nothing) >>= assertProblem "reference_unresolved"
            call (api.validatePassage member (Just "member-proof") reference capture) >>= assertProblem "reference_unresolved"
            call (api.resolvePassage member (Just "member-proof") reference attachment) >>= assertProblem "reference_unresolved"
            _ <- call (api.setRole owner Nothing (Just "restore-team") (RoleRequest "team" Viewer True)) >>= success
            stale <- call (api.setCurrent owner (Just "owner-proof") (Just "rollback") (MoveCurrent first.revision (Just (CurrentPrecondition (Just first.revision)))))
            case stale of
              Conflict problem -> problem.actualCurrent @?= Just second.revision
              other -> assertFailure ("expected current conflict, got " <> show other)
            _ <- call (api.setCurrent owner (Just "owner-proof") (Just "rollback") (MoveCurrent first.revision (Just (CurrentPrecondition (Just second.revision))))) >>= success
            current <- call (api.current member (Just "member-proof")) >>= success
            current.revision @?= first.revision
            unchanged <- call resolveAsOwner >>= success
            unchanged @?= PassageResolution attachment pinned.revision Unchanged (Just selector.position) Nothing Revision

            _ <- runStore (rebuildPublicationProjection publication) >>= requireRight >>= requireRight
            revisions <- call (api.history author Nothing noPageArgs Nothing) >>= pageSuccess
            map (\edge -> edge.node.agentSession) revisions.edges @?= replicate 2 (Just "agent-session")
            call (api.erase member (Just "member-proof") (Just "forbidden-erase")) >>= assertProblem "permission_denied"
            _ <- call (api.transfer owner (Just "owner-proof") (Just "transfer") (TransferOwnership "member")) >>= success
            changedOwner <- call (api.activity member Nothing noPageArgs [ActivityKindParam "owner_transferred"]) >>= pageSuccess
            map (\edge -> edge.node.owner) changedOwner.edges @?= [Just "member"]
            call (api.erase owner (Just "owner-proof") (Just "old-owner-erase")) >>= assertProblem "permission_denied"
            _ <- call (api.history member (Just "member-proof") noPageArgs Nothing) >>= pageSuccess
            writeIORef outage True
            call (api.detail author Nothing) >>= assertProblem "authorization_unavailable"
            call (api.detail member Nothing) >>= assertProblem "authorization_unavailable"
            call (api.detail member (Just "member-proof")) >>= assertProblem "authorization_unavailable"
            call (api.viewGrant first.revision member (Just "member-proof")) >>= assertProblem "authorization_unavailable"
            writeIORef outage False
            _ <- call (api.withdraw second.revision member Nothing (Just "withdraw-second") (WithdrawRequest "Superseded" Nothing)) >>= success
            withdrawnPicture <- getThumbnail second.revision member []
            let withdrawnPath = "/v1/publications/" <> KindID.toText publication <> "/revisions/" <> second.revision
            withdrawnRevision <- getApi withdrawnPath member []
            Http.responseStatus withdrawnPicture @?= Http.responseStatus withdrawnRevision
            decode @Value (Http.responseBody withdrawnPicture) @?= decode @Value (Http.responseBody withdrawnRevision)
            call (memberSource (Just second.sequence) (Just secondToken)) >>= assertProblem "revision_withdrawn"
            surviving <- call (memberSource Nothing Nothing) >>= success
            surviving.revision @?= DiscussionRevision first.sequence firstToken
            let resolveAsMember = api.resolvePassage member (Just "member-proof") reference attachment
            third <- publishPage (Just "third") "<p>Serving HTML / Serving HTML</p>" (Just (CurrentPrecondition (Just first.revision)))
            ambiguous <- call resolveAsMember >>= success
            ambiguous @?= PassageResolution attachment (DiscussionRevision third.sequence ("sha256:" <> third.digest)) Ambiguous Nothing (Just [PassagePosition 0 12, PassagePosition 15 27]) QuoteContext
            _ <- call (api.withdraw first.revision member Nothing (Just "withdraw-original") (WithdrawRequest "Superseded" Nothing)) >>= success
            call (memberSource (Just first.sequence) (Just firstToken)) >>= assertProblem "revision_withdrawn"
            call resolveAsMember >>= (@?= Success ambiguous)
            call (api.validatePassage member Nothing reference capture) >>= assertProblem "revision_unavailable"
            fourth <- publishPage (Just "fourth") "<p>No selection</p>" (Just (CurrentPrecondition (Just third.revision)))
            orphaned <- call resolveAsMember >>= success
            orphaned @?= PassageResolution attachment (DiscussionRevision fourth.sequence ("sha256:" <> fourth.digest)) Orphaned Nothing Nothing Quote
            shelf <- KindID.genKindID @"col"
            shelved <- KindID.genKindID @"pub"
            let collected = publicationClient (KindID.toText shelved)
                assign role = atomicModifyIORef' collectionRoles (\current -> (Map.insert shelf [(Auth.PersonSubject "member", role)] current, ()))
                detail = call (collected.detail member Nothing)
            _ <- call (collected.create owner Nothing (Just "shelved") (PublicationDraft "Collected" Nothing Nothing)) >>= success
            detail >>= assertProblem "permission_denied"
            assign Auth.Viewer
            writeIORef memberships (Map.singleton shelved shelf)
            viewed <- detail >>= success
            viewed.capabilities @?= ["view"]
            included <- call (serviceClient.management.list member Nothing (forwardPage 100 Nothing) Nothing Nothing Nothing Nothing) >>= pageSuccess
            assertBool "collection viewer sees publication" (elem (KindID.toText shelved) (map (\edge -> edge.node.publication) included.edges))
            call (collected.retitle member Nothing (Just "denied") (PublicationDraft "Denied" Nothing Nothing)) >>= assertProblem "permission_denied"
            assign Auth.Manager
            _ <- call (collected.archive member Nothing (Just "archive")) >>= success
            _ <- call (collected.restore administrator Nothing (Just "restore")) >>= success
            actions <- call (collected.activity owner Nothing noPageArgs [ActivityKindParam "archived", ActivityKindParam "restored"]) >>= pageSuccess
            map (\edge -> edge.node.administrative) actions.edges @?= [True, False]
            assign Auth.Owner
            managed <- detail >>= success
            assertBool "collection ownership stops at management" (elem "manage" managed.capabilities && notElem "erase" managed.capabilities)
            call (collected.erase member Nothing (Just "cannot-erase")) >>= assertProblem "permission_denied"
            writeIORef memberships Map.empty
            detail >>= assertProblem "permission_denied"
            board <- KindID.genKindID @"col"
            let boardId = KindID.toText board
                boardApi = collectionClient boardId
                draft = C.CollectionDraft "Board reviews" Nothing
                createBoard = boardApi.create owner Nothing (Just "k1") draft
                freshCollection = KindID.genKindID @"col"
                listBoards token relation query = do
                  listed <- call (serviceClient.collections.list token Nothing (forwardPage 100 Nothing) relation query Nothing) >>= pageSuccess
                  pure (map (\edge -> edge.node.collection) listed.edges)
                boardDetail token = call (boardApi.detail token Nothing)
            createdBoard <- call createBoard >>= success
            createdBoard @?= C.CollectionResult boardId True
            call createBoard >>= (@?= Success createdBoard)
            call (boardApi.rename owner Nothing (Just "k1") draft) >>= assertProblem "operation_key_conflict"
            call (boardApi.create owner Nothing (Just "k1") (C.CollectionDraft "Other" Nothing)) >>= assertProblem "operation_key_conflict"
            call (boardApi.create owner Nothing (Just "other") draft) >>= assertProblem "collection_exists"
            call (boardApi.create owner Nothing Nothing draft) >>= assertProblem "idempotency_key"
            call ((collectionClient "col_x").create owner Nothing (Just "bad") draft) >>= assertProblem "collection_id"
            agentBoard <- freshCollection
            let agentBoardApi = collectionClient (KindID.toText agentBoard)
            call (agentBoardApi.create owner Nothing (Just "blank") (C.CollectionDraft " " Nothing)) >>= assertProblem "title"
            call (agentBoardApi.create (Just "Bearer orphan") Nothing (Just "no-owner") draft) >>= assertProblem "owner_required"
            call (agentBoardApi.create (Just "Bearer unreachable") Nothing (Just "down") draft) >>= assertProblem "authorization_unavailable"
            let createAgentBoard = call (agentBoardApi.create author Nothing (Just "by-agent") (C.CollectionDraft "Agent" Nothing))
            writeIORef failProvision True
            createAgentBoard >>= assertProblem "authorization_unavailable"
            call (agentBoardApi.detail owner Nothing) >>= assertProblem "collection_unavailable"
            writeIORef failProvision False
            _ <- createAgentBoard >>= success
            byAgent <- call (agentBoardApi.detail author Nothing) >>= success
            byAgent.summary.owner @?= "owner"
            byAgent.capabilities @?= ["view", "contribute"]
            forM_ [owner, administrator] $ \who -> do
              found <- boardDetail who >>= success
              found.summary.publicationCount @?= 0
              found.capabilities @?= ["view", "contribute", "manage", "delete"]
              listBoards who (Just AnyRelation) (Just "board") >>= (@?= [boardId])
            boardDetail member >>= assertProblem "collection_unavailable"
            listBoards member Nothing Nothing >>= (@?= [])
            listBoards administrator (Just Owned) Nothing >>= (@?= [])
            forM_ ["/v1/publications", "/v1/collections"] $ \path -> do
              invalid <- getApi (path <> "?relation=bogus") owner []
              thumbnailProblem "invalid_filter" status400 invalid
              (.parameter) <$> decode @RelayPageError (Http.responseBody invalid) @?= Just (Just "relation")
            invalidSort <- getApi "/v1/collections?sort=bogus" owner []
            thumbnailProblem "invalid_filter" status400 invalidSort
            (.parameter) <$> decode @RelayPageError (Http.responseBody invalidSort) @?= Just (Just "sort")
            let createSuggestion name = do
                  cid <- KindID.toText <$> freshCollection
                  _ <- call ((collectionClient cid).create owner Nothing (Just "create") (C.CollectionDraft name Nothing)) >>= success
                  pure (C.CollectionSuggestion cid name "owner")
                suggest who query relation limit = call (serviceClient.collections.suggestions who Nothing query relation limit) >>= success
                boardChoice = C.CollectionSuggestion boardId "Board reviews" "owner"
                noSuggestions = C.CollectionSuggestions [] False
            annual <- createSuggestion "Annual board pack"
            keyboard <- createSuggestion "Keyboard research"
            percent <- createSuggestion "100% done"
            forM_ [owner, administrator] $ \who -> do
              suggest who (Just " BoA ") Nothing Nothing >>= (@?= C.CollectionSuggestions [boardChoice, annual, keyboard] False)
              recent <- listBoards who Nothing Nothing
              blank <- suggest who (Just "  ") Nothing Nothing
              map (.collection) blank.suggestions @?= recent
              blank.hasMore @?= False
              suggest who Nothing Nothing Nothing >>= (@?= blank)
            suggest owner (Just "boa") Nothing (Just 1) >>= (@?= C.CollectionSuggestions [boardChoice] True)
            suggest owner (Just "100%") Nothing Nothing >>= (@?= C.CollectionSuggestions [percent] False)
            suggest owner (Just "%") Nothing Nothing >>= (@?= C.CollectionSuggestions [percent] False)
            suggest owner (Just "_") Nothing Nothing >>= (@?= noSuggestions)
            suggest owner (Just "\\") Nothing Nothing >>= (@?= noSuggestions)
            suggest member Nothing Nothing Nothing >>= (@?= noSuggestions)
            suggest administrator Nothing (Just Owned) Nothing >>= (@?= noSuggestions)
            annualId <- requireRight (KindID.parseText @"col" annual.collection)
            let adminViewer change target =
                  authority.changeCollectionRelations target "suggestion-fixture" [change (Auth.PersonSubject "administrator") Auth.Viewer] >>= requireRight
                grantedSuggestion = suggest administrator (Just "boa") (Just Granted) (Just 1)
            grantedSuggestion >>= (@?= noSuggestions)
            adminViewer Auth.PutRelation annualId
            grantedSuggestion >>= (@?= C.CollectionSuggestions [annual] False)
            adminViewer Auth.PutRelation board
            grantedSuggestion >>= (@?= C.CollectionSuggestions [boardChoice] True)
            adminViewer Auth.RemoveRelation annualId
            adminViewer Auth.RemoveRelation board
            grantedSuggestion >>= (@?= noSuggestions)
            let suggestionPath = "/v1/collections/suggestions"
            forM_ ["0", "21", "1.5", "bad"] $ \value ->
              getApi (suggestionPath <> "?limit=" <> value) owner [] >>= thumbnailProblem "page_limit" status400
            forM_ ["relation=bogus", "q=%00", "q=" <> Text.replicate 201 "a"] $ \param ->
              getApi (suggestionPath <> "?" <> param) owner [] >>= thumbnailProblem "bad_request" status400
            getApi suggestionPath Nothing [] >>= thumbnailProblem "invalid_credentials" status401
            getApi (suggestionPath <> "?limit=bad") Nothing [] >>= thumbnailProblem "invalid_credentials" status401
            let renameBoard who key = call (boardApi.rename who Nothing (Just key) (C.CollectionDraft "Reports" (Just "Team")))
            renameBoard owner "rename" >>= (@?= Success createdBoard)
            renameBoard owner "noop" >>= (@?= Success (C.CollectionResult boardId False))
            renamed <- boardDetail owner >>= success
            renamed.summary.title @?= "Reports"
            atomicModifyIORef' collectionRoles (\rs -> (Map.adjust ((Auth.PersonSubject "member", Auth.Viewer) :) board rs, ()))
            suggest member Nothing (Just AnyRelation) Nothing >>= (@?= C.CollectionSuggestions [C.CollectionSuggestion boardId "Reports" "owner"] False)
            suggest member Nothing (Just Editable) Nothing >>= (@?= noSuggestions)
            renameBoard member "denied" >>= assertProblem "permission_denied"
            let grantEditor = call (boardApi.setRole owner Nothing (Just "editor") (RoleRequest "member" Editor True))
            grantEditor >>= (@?= Success createdBoard)
            grantEditor >>= (@?= Success createdBoard)
            editor <- boardDetail member >>= success
            editor.capabilities @?= ["view", "contribute"]
            let editors who = call (boardApi.listRoles EditorRole who Nothing noPageArgs)
            holders <- editors owner >>= pageSuccess
            map (.node) holders.edges @?= [RoleAssignment "member" PersonKind EditorRole]
            editors member >>= \case
              PageForbidden e -> e.code @?= "permission_denied"
              _ -> assertFailure "editor read roles"
            editors author >>= \case
              PageNotFound e -> e.code @?= "collection_unavailable"
              _ -> assertFailure "outsider read roles"
            getApi ("/v1/collections/" <> boardId <> "/roles/bogus") owner [] >>= thumbnailProblem "collection_unavailable" status404
            call (boardApi.setRole owner Nothing (Just "unknown") (RoleRequest "stranger" Viewer True)) >>= assertProblem "permission_denied"
            _ <- call (boardApi.setRole administrator Nothing (Just "grant") (RoleRequest "operator" Viewer True)) >>= success
            let transferBoard who = call (boardApi.transfer owner Nothing (Just ("to-" <> who)) (TransferOwnership who))
            transferBoard "operator" >>= assertProblem "owner"
            transferBoard "owner" >>= (@?= Success (C.CollectionResult boardId False))
            transferBoard "member" >>= (@?= Success createdBoard)
            boardDetail owner >>= assertProblem "collection_unavailable"
            transferred <- boardDetail member >>= success
            transferred.summary.owner @?= "member"
            feed <- call (boardApi.activity member Nothing noPageArgs) >>= pageSuccess
            map (\e -> e.node.administrative) feed.edges @?= [False, True, False, False, False]
            map (\e -> e.node.roleChanges) feed.edges @?= [Nothing, Just [RoleChangeView "operator" "viewer" True], Just [RoleChangeView "member" "editor" True], Nothing, Nothing]
            map (\e -> e.node.title) feed.edges @?= [Nothing, Nothing, Nothing, Just "Reports", Just "Board reviews"]
            let sql :: Tx.Transaction a -> IO a
                sql action = runStore (runTransaction action) >>= requireRight
                command text arg = sql (Tx.statement arg (preparable text (Enc.param (Enc.nonNullable Enc.text)) Dec.noResult))
                verify text arg = do
                  result <- sql (Tx.statement arg (preparable text (Enc.param (Enc.nonNullable Enc.text)) (Dec.singleRow (Dec.column (Dec.nonNullable Dec.bool)))))
                  assertBool (Text.unpack text) result
                newGroup = do
                  c <- freshCollection
                  let group = collectionClient (KindID.toText c)
                  _ <- call (group.create owner Nothing (Just "group") draft) >>= success
                  pure (c, group)
                interruptedDelete group = do
                  writeIORef failClear True
                  call (group.delete owner Nothing (Just "d1")) >>= assertProblem "authorization_unavailable"
                  writeIORef failClear False
            (groupId, group) <- newGroup
            _ <- call (group.setRole owner Nothing (Just "share") (RoleRequest "member" Viewer True)) >>= success
            extra <- KindID.genKindID @"pub"
            let extraApi = publicationClient (KindID.toText extra)
            _ <- call (extraApi.create owner Nothing (Just "extra") (PublicationDraft "Extra" Nothing Nothing)) >>= success
            now <- getCurrentTime
            forM_ [shelved, extra] $ \pub -> do
              sql (Collections.putMembership pub groupId "owner" now) >>= (@?= True)
              authority.changeRelations pub "seed" [Auth.JoinCollection groupId] >>= (@?= Right ())
              _ <- call ((publicationClient (KindID.toText pub)).detail member Nothing) >>= success
              pure ()
            call (group.delete member Nothing (Just "denied")) >>= assertProblem "permission_denied"
            interruptedDelete group
            readIORef memberships >>= (@?= Map.empty)
            let groupText = KindID.toText groupId
            verify "SELECT status='active' FROM hanmoto.collections WHERE collection_id=$1" groupText
            forM_ [1 :: Int, 2] $ \_ -> call (group.delete owner Nothing (Just "d1")) >>= (@?= Success (C.CollectionResult groupText True))
            verify "SELECT status='deleted' AND title IS NULL AND description IS NULL AND NOT EXISTS (SELECT FROM hanmoto.collection_members WHERE collection_id=$1) AND (SELECT array_agg(kind) FROM hanmoto.collection_activity WHERE collection_id=$1)=ARRAY['deleted'] AND (SELECT count(*) FROM hanmoto.collection_intents WHERE collection_id=$1)=1 FROM hanmoto.collections WHERE collection_id=$1" groupText
            forM_ [owner, administrator] $ \who -> do
              call (group.detail who Nothing) >>= assertProblem "collection_unavailable"
              listBoards who Nothing Nothing >>= assertBool "deleted collection excluded" . notElem groupText
              suggest who (Just "Board reviews") Nothing Nothing >>= (@?= noSuggestions)
            call (group.create owner Nothing (Just "again") draft) >>= assertProblem "collection_exists"
            forM_ [collected, extraApi] $ \p -> do
              _ <- call (p.detail owner Nothing) >>= success
              call (p.detail member Nothing) >>= assertProblem "permission_denied"
            (_, otherGroup) <- newGroup
            interruptedDelete otherGroup
            call (otherGroup.delete administrator Nothing (Just "d2")) >>= assertProblem "collection_unavailable"
            _ <- call (otherGroup.delete owner Nothing (Just "d1")) >>= success
            (abandonedId, abandoned) <- newGroup
            interruptedDelete abandoned
            command "UPDATE hanmoto.collection_intents SET created_at=now()-interval '2 minutes' WHERE collection_id=$1" (KindID.toText abandonedId)
            recoverCollectionDeletes settings
            verify "SELECT status='deleted' FROM hanmoto.collections WHERE collection_id=$1" (KindID.toText abandonedId)
            forM_ [Auth.JoinCollection, Auth.LeaveCollection] $ \relation -> do
              (blockedId, blocked) <- newGroup
              let key = KindID.toText blockedId
                  remove = call (blocked.delete owner Nothing (Just "blocked"))
                  reserve change op = runStore (Roles.reserveRoleIntent extra (Roles.RoleIntent "owner" Nothing op op [change] Nothing (Just False))) >>= requireRight
                  finish op = command "UPDATE hanmoto.publication_role_intents SET result='{}' WHERE operation_key=$1" op
              reserve (relation blockedId) key
              remove >>= assertProblem "collection_conflict"
              _ <- call (blocked.detail owner Nothing) >>= success
              verify "SELECT (SELECT count(*) FROM hanmoto.collection_intents WHERE collection_id=$1)=1 AND (SELECT count(*) FROM hanmoto.collection_activity WHERE collection_id=$1)=1" key
              finish key
              reserve (Auth.PutRelation (Auth.PersonSubject "member") Auth.Viewer) ("role-" <> key)
              _ <- remove >>= success
              command "DELETE FROM hanmoto.publication_role_intents WHERE operation_key IN ($1,'role-'||$1)" key
            -- Placement, removal and listings name and filter by collection.
            (ca, a) <- newGroup
            (cb, b) <- newGroup
            pub <- KindID.genKindID @"pub"
            missingId <- freshCollection
            let pid = KindID.toText pub
                ta = KindID.toText ca
                tb = KindID.toText cb
                item = publicationClient pid
                createItem who key target = call (item.create who Nothing (Just key) (PublicationDraft "Member" Nothing target))
                put who key target = call (item.placeInCollection who Nothing (Just key) (CollectionMembership target))
                leave who key = call (item.leaveCollection who Nothing (Just key))
                grant group key who role present = call (group.setRole owner Nothing (Just key) (RoleRequest who role present)) >>= success
                local key who role present = call (item.setRole owner Nothing (Just key) (RoleRequest who role present))
                changesFor client = do
                  events <- call (client.activity owner Nothing (forwardPage 100 Nothing) [ActivityKindParam "collection_changed"]) >>= pageSuccess
                  pure (map (\e -> (e.node.collection, e.node.previousCollection, e.node.administrative)) events.edges)
                counts group = do
                  found <- call (group.detail owner Nothing) >>= success
                  pure found.summary.publicationCount
                inherited who args = call (item.inheritedRoles ViewerRole who Nothing args)
                noHolders request = do
                  writeIORef readsOfHolders 0
                  request >>= \case
                    PageUnavailable problem -> problem.code @?= "database_unavailable"
                    _ -> assertFailure "expected inherited role read to wait for recovery"
                  readIORef readsOfHolders >>= (@?= 0)
                listing who c = do
                  found <- call (serviceClient.management.list who Nothing noPageArgs Nothing Nothing Nothing (Just c)) >>= pageSuccess
                  pure (map (\e -> (e.node.publication, e.node.collection)) found.edges)
                ref title = Just (CollectionRef ta title)
                readRef who = do
                  found <- call (item.detail who Nothing) >>= success
                  pure found.summary.collection
                checkLink expected = (Map.lookup pub <$> readIORef memberships) >>= (@?= expected)
                interrupted :: IO (Outcome a) -> IO ()
                interrupted action = do
                  writeIORef failProvision True
                  action >>= assertProblem "authorization_unavailable"
                  writeIORef failProvision False
                recover = recoverMembershipIntents settings
            _ <- createItem owner "make" Nothing >>= success
            readRef owner >>= (@?= Nothing)
            _ <- grant a "view" "member" Viewer True
            let placed = Success (MembershipResult pid (Just ta) True)
                removed = Success (MembershipResult pid Nothing True)
            put owner "put" ta >>= (@?= placed)
            put owner "put" ta >>= (@?= placed)
            put owner "put" tb >>= assertProblem "operation_key_conflict"
            local "put" "member" Viewer True >>= assertProblem "operation_key_conflict"
            viewedMember <- call (item.detail member Nothing) >>= success
            viewedMember.capabilities @?= ["view"]
            call (item.retitle member Nothing (Just "retitle") (PublicationDraft "Denied" Nothing Nothing)) >>= assertProblem "permission_denied"
            call (item.retitle owner Nothing (Just "retitle") (PublicationDraft "Bad" Nothing (Just tb))) >>= assertProblem "bad_request"
            readRef owner >>= (@?= ref (Just draft.title))
            listing member ta >>= (@?= [(pid, ref (Just draft.title))])
            listing owner (KindID.toText missingId) >>= (@?= [])
            getApi "/v1/publications?collection=bad" owner [] >>= thumbnailProblem "invalid_filter" status400
            adminPage <- call (serviceClient.administration.publications administrator Nothing (forwardPage 100 Nothing) Nothing Nothing Nothing) >>= pageSuccess
            [e.node.collection | e <- adminPage.edges, e.node.publication == pid] @?= [ref (Just draft.title)]
            inheritedPage <- inherited owner noPageArgs >>= pageSuccess
            map (.node) inheritedPage.edges @?= [RoleAssignment "member" PersonKind ViewerRole]
            inherited member noPageArgs >>= \case
              PageForbidden e -> e.code @?= "permission_denied"
              _ -> assertFailure "viewer read inherited roles"
            leave owner "leave" >>= (@?= removed)
            call (item.detail member Nothing) >>= assertProblem "permission_denied"
            leave owner "again" >>= (@?= Success (MembershipResult pid Nothing False))
            inherited owner noPageArgs >>= \case
              PageNotFound e -> e.code @?= "collection_unavailable"
              _ -> assertFailure "absent membership"
            forM_ [groupText, KindID.toText missingId] $ \c -> put owner "missing" c >>= assertProblem "collection_unavailable"
            put owner "invalid" "bad" >>= assertProblem "collection_id"
            _ <- local "editor" "operator" Editor True >>= success
            _ <- grant a "editor" "operator" Editor True
            put author "editor" ta >>= assertProblem "permission_denied"
            _ <- local "manage" "member" Manager True >>= success
            put member "other" tb >>= assertProblem "collection_unavailable"
            put member "view" ta >>= assertProblem "permission_denied"
            runStore (Roles.reserveRoleIntent pub (Roles.RoleIntent "owner" Nothing "revoke" "revoke" [Auth.RemoveRelation (Auth.PersonSubject "member") Auth.Manager] Nothing (Just False))) >>= requireRight
            _ <- grant b "editor" "member" Editor True
            put member "revoked" tb >>= assertProblem "permission_denied"
            runStore (Roles.pendingRoleIntent pub) >>= requireRight >>= (@?= Nothing)
            checkLink Nothing
            interrupted (put owner "lost" ta)
            recover
            put owner "lost" ta >>= (@?= placed)
            changesFor item >>= (@?= [(Just ta, Nothing, False), (Nothing, Just ta, False), (Just ta, Nothing, False)])
            _ <- local "direct" "operator" Viewer True >>= success
            _ <- grant a "unedit" "operator" Editor False
            readRef author >>= (@?= ref Nothing)
            listing author ta >>= (@?= [(pid, ref Nothing)])
            _ <- grant a "manage" "member" Manager True
            leave member "self" >>= (@?= removed)
            leave member "self" >>= (@?= removed)
            leave member "different" >>= assertProblem "permission_denied"
            leave author "self" >>= assertProblem "permission_denied"
            afterSelf <- changesFor item
            length afterSelf @?= 4
            take 1 afterSelf @?= [(Nothing, Just ta, False)]
            interrupted (put owner "resume" ta)
            _ <- local "settle" "operator" Viewer False >>= success
            put owner "resume" ta >>= (@?= placed)
            interrupted (leave member "lost-self")
            leave member "lost-self" >>= (@?= removed)
            put owner "again-a" ta >>= (@?= placed)
            leave administrator "operator" >>= (@?= removed)
            take 1 <$> changesFor item >>= (@?= [(Nothing, Just ta, True)])
            _ <- grant a "unmanage" "member" Manager False
            _ <- grant a "agent" "operator" Editor True
            createdId <- KindID.genKindID @"pub"
            let createdApi = publicationClient (KindID.toText createdId)
                createInside c = call (createdApi.create author Nothing (Just "inside") (PublicationDraft "Inside" Nothing (Just c)))
            made <- createInside ta >>= success
            _ <- call (createdApi.detail member Nothing) >>= success
            createInside tb >>= assertProblem "operation_key_conflict"
            _ <- grant a "remove-agent" "operator" Editor False
            createInside ta >>= (@?= Success made)
            changesFor createdApi >>= (@?= [(Just ta, Nothing, False)])
            verify "SELECT count(*)=2 FROM hanmoto.publication_activity WHERE publication_id=$1 AND kind IN ('created','collection_changed')" (KindID.toText createdId)
            -- Move under a reader, while it waits for the source fence.
            put owner "for-move" ta >>= (@?= placed)
            let raceRead args = do
                  response <- newEmptyMVar
                  writeIORef readsOfHolders 0
                  CJ.withCollectionFence
                    publisher.database
                    CJ.ExclusiveFence
                    ca
                    ( do
                        _ <- forkIO (inherited owner args >>= putMVar response)
                        let waitForReader = do
                              waiting <- sql (Tx.statement () (preparable "SELECT EXISTS (SELECT FROM pg_locks WHERE locktype='advisory' AND mode='ShareLock' AND NOT granted)" Enc.noParams (Dec.singleRow (Dec.column (Dec.nonNullable Dec.bool)))))
                              if waiting then pure () else threadDelay 10000 >> waitForReader
                        timeout 5000000 waitForReader >>= (@?= Just ())
                        sql (Collections.putMembership pub cb "owner" now) >>= (@?= True)
                    )
                    >>= requireRight
                  noHolders (takeMVar response)
                  sql (Collections.putMembership pub ca "owner" now) >>= (@?= True)
            _ <- grant a "other-viewer" "viewer-fixture-2" Viewer True
            firstPage <- inherited owner (forwardPage 1 Nothing) >>= pageSuccess
            let continuation = forwardPage 1 firstPage.pageInfo.endCursor
            raceRead noPageArgs
            raceRead continuation
            _ <- grant b "manage" "member" Manager True
            _ <- grant b "viewer" "operator" Viewer True
            interrupted (put owner "move" tb)
            checkLink (Just cb)
            noHolders (inherited member noPageArgs)
            noHolders (inherited member continuation)
            inherited author noPageArgs >>= \case
              PageForbidden e -> e.code @?= "permission_denied"
              _ -> assertFailure "recovery leaked membership"
            forM_ [(a, ta), (b, tb)] $ \(g, c) -> do
              call (g.delete owner Nothing (Just "delete")) >>= assertProblem "collection_conflict"
              verify "SELECT NOT EXISTS (SELECT FROM hanmoto.collection_intents WHERE collection_id=$1 AND operation_key='delete')" c
            recover
            recover
            put owner "move" tb >>= (@?= Success (MembershipResult pid (Just tb) True))
            moved <- inherited member noPageArgs >>= pageSuccess
            map (.node) moved.edges @?= [RoleAssignment "operator" AgentKind ViewerRole]
            take 1 <$> changesFor item >>= (@?= [(Just tb, Just ta, False)])
            verify "SELECT count(*)=1 FROM hanmoto.collection_activity WHERE collection_id=$1 AND kind='publication_added'" tb
            interruptedDelete b
            noHolders (inherited owner noPageArgs)
            leave owner "blocked" >>= assertProblem "collection_conflict"
            call (item.erase owner Nothing (Just "blocked")) >>= assertProblem "collection_conflict"
            call (createdApi.placeInCollection owner Nothing (Just "blocked") (CollectionMembership tb)) >>= assertProblem "collection_conflict"
            _ <- call (b.delete owner Nothing (Just "d1")) >>= success
            recover
            take 1 <$> changesFor item >>= (@?= [(Nothing, Just tb, False)])
            verify "SELECT array_agg(kind)=ARRAY['deleted'] FROM hanmoto.collection_activity WHERE collection_id=$1" tb
            sameId <- KindID.genKindID @"pub"
            let same = publicationClient (KindID.toText sameId)
            _ <- call (same.create owner Nothing (Just "same") (PublicationDraft "Shared key" Nothing (Just ta))) >>= success
            _ <- call (same.leaveCollection owner Nothing (Just "same")) >>= success
            changesFor same >>= (@?= [(Nothing, Just ta, False), (Just ta, Nothing, False)])
            verify "SELECT count(*)=2 FROM hanmoto.collection_activity WHERE details->>'publication'=$1" (KindID.toText sameId)
            put owner "erase-a" ta >>= (@?= placed)
            counts a >>= (@?= 2)
            let eraseItem key = call (item.erase owner Nothing (Just key))
            eraseItem "make" >>= assertProblem "operation_key_conflict"
            checkLink (Just ca)
            counts a >>= (@?= 2)
            interrupted (eraseItem "erase")
            counts a >>= (@?= 1)
            sql (Roles.readLinkCleanup pub) >>= (@?= Just ca)
            verify "SELECT status='erased' FROM hanmoto.publication_catalog WHERE publication_id=$1" pid
            recover
            recover
            checkLink Nothing
            sql (Roles.readLinkCleanup pub) >>= (@?= Nothing)
            _ <- eraseItem "erase" >>= success
            verify "SELECT count(*)=1 FROM hanmoto.collection_activity WHERE source_key='member:'||$1||':erased' AND kind='publication_removed'" pid
            let readRoleChanges target = do
                  events <- call ((publicationClient target).activity owner Nothing (forwardPage 100 Nothing) [ActivityKindParam "role_changed"]) >>= pageSuccess
                  pure [change | e <- events.edges, Just changes <- [e.node.roleChanges], change <- changes]
            exerciseCli port readRoleChanges $ \published -> do
              identifier <- requireRight (KindID.parseText @"pub" published.publication)
              atomicModifyIORef' roles (\grants -> (Map.adjust ((Auth.AgentSubject "operator", Auth.Manager) :) identifier grants, ()))
              let cliApi = publicationClient published.publication
              _ <- call (cliApi.setLabel "reviewed" author Nothing (Just "cli-label") (LabelRevision published.revision)) >>= success
              pure ()
            readingShelf <- KindID.genKindID @"col"
            readingFirst <- KindID.genKindID @"pub"
            readingSecond <- KindID.genKindID @"pub"
            let readingShelfId = KindID.toText readingShelf
                readingFirstId = KindID.toText readingFirst
                readingIds = [readingFirstId, KindID.toText readingSecond]
                readingTitle = "Granted reading fixture"
                listReading who status relation target = do
                  result <- call (serviceClient.management.list who Nothing (forwardPage 100 Nothing) status relation (Just readingTitle) target) >>= pageSuccess
                  pure (map (\edge -> edge.node.publication) result.edges)
                listReadingShelf who relation = listBoards who relation (Just readingTitle)
                activeReading who relation = listReading who Nothing relation (Just readingShelfId)
                archivedReading who relation = listReading who (Just StatusArchived) relation (Just readingShelfId)
                adminSubject = Auth.PersonSubject "administrator"
                memberSubject = Auth.PersonSubject "member"
                teamSubject = Auth.TeamMembers "team"
                changePage change who role = authority.changeRelations readingFirst "reading-fixture" [change who role] >>= requireRight
                changeShelf change who = authority.changeCollectionRelations readingShelf "reading-fixture" [change who Auth.Viewer] >>= requireRight
                checkMember expectedPages expectedShelves = do
                  ordinary <- activeReading member (Just AnyRelation)
                  sort ordinary @?= sort expectedPages
                  activeReading member (Just Granted) >>= (@?= ordinary)
                  listReadingShelf member (Just AnyRelation) >>= (@?= expectedShelves)
                  listReadingShelf member (Just Granted) >>= (@?= expectedShelves)
            _ <- call ((collectionClient readingShelfId).create owner Nothing (Just "reading-shelf") (C.CollectionDraft readingTitle Nothing)) >>= success
            forM_ readingIds $ \identifier -> do
              _ <- call ((publicationClient identifier).create owner Nothing (Just "reading-page") (PublicationDraft readingTitle Nothing (Just readingShelfId))) >>= success
              pure ()
            forM_ [Nothing, Just AnyRelation] $ \relation -> do
              sort <$> activeReading administrator relation >>= (@?= sort readingIds)
              listReadingShelf administrator relation >>= (@?= [readingShelfId])
            activeReading administrator (Just Granted) >>= (@?= [])
            listReadingShelf administrator (Just Granted) >>= (@?= [])
            changePage Auth.PutRelation adminSubject Auth.Viewer
            activeReading administrator (Just Granted) >>= (@?= [readingFirstId])
            listReadingShelf administrator (Just Granted) >>= (@?= [])
            changePage Auth.RemoveRelation adminSubject Auth.Viewer
            changeShelf Auth.PutRelation adminSubject
            sort <$> activeReading administrator (Just Granted) >>= (@?= sort readingIds)
            listReadingShelf administrator (Just Granted) >>= (@?= [readingShelfId])
            changeShelf Auth.RemoveRelation adminSubject
            activeReading administrator (Just Granted) >>= (@?= [])
            listReadingShelf administrator (Just Granted) >>= (@?= [])

            forM_ [memberSubject, teamSubject] $ \subject -> do
              changePage Auth.PutRelation subject Auth.Viewer
              checkMember [readingFirstId] []
              changePage Auth.RemoveRelation subject Auth.Viewer
            changeShelf Auth.PutRelation teamSubject
            checkMember readingIds [readingShelfId]
            changeShelf Auth.RemoveRelation teamSubject
            checkMember [] []

            _ <- call ((publicationClient readingFirstId).archive owner Nothing (Just "archive-reading")) >>= success
            archivedReading administrator (Just AnyRelation) >>= (@?= [readingFirstId])
            archivedReading administrator (Just Granted) >>= (@?= [])
            changePage Auth.PutRelation adminSubject Auth.Viewer
            archivedReading administrator (Just Granted) >>= (@?= [readingFirstId])
            changePage Auth.RemoveRelation adminSubject Auth.Viewer
            forM_ [(Auth.Viewer, []), (Auth.Manager, [readingFirstId])] $ \(role, expected) -> do
              changePage Auth.PutRelation memberSubject role
              archivedReading member (Just AnyRelation) >>= (@?= expected)
              archivedReading member (Just Granted) >>= (@?= expected)
              changePage Auth.RemoveRelation memberSubject role

applyChanges :: [Auth.RelationChange] -> [(Auth.Subject, Auth.Relation)] -> [(Auth.Subject, Auth.Relation)]
applyChanges changes roles = Set.toList (foldl update (Set.fromList roles) changes)
  where
    update current (Auth.PutRelation subject relation) = Set.insert (subject, relation) current
    update current (Auth.RemoveRelation subject relation) = Set.delete (subject, relation) current
    update current Auth.LinkPolicy = current
    update current (Auth.JoinCollection _) = current
    update current (Auth.LeaveCollection _) = current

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
  InternalFault problem -> problem.code @?= expected
  Unavailable problem -> problem.code @?= expected

rolePage :: PageRequest -> [Auth.Subject] -> Connection Auth.Subject
rolePage request subjects = mkConnection roleSort request (take (request.pageSize + 1) remaining)
  where
    roleSort = SortSpec (KeyColumn "subject" Asc subjectText textKey :| [])
    canonical = sortOn subjectText subjects
    ordered = case request.direction of Forward -> canonical; Backward -> reverse canonical
    remaining = maybe ordered (\cursor -> drop 1 (dropWhile ((/= cursor) . mintCursor roleSort) ordered)) request.cursor

pageSuccess :: PageOutcome a -> IO (Connection a)
pageSuccess (PageOk value) = pure value
pageSuccess _ = assertFailure "expected a successful page"

success :: Outcome a -> IO a
success (Success value) = pure value
success outcome = assertProblem "test_expected_success" outcome >> assertFailure "expected success"

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure
