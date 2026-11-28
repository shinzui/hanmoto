-- | Plan 6 M1 acceptance: Mori project associations over real PostgreSQL.
--
-- The authority and Mori are fixtures. The fixture Mori resolves
-- @mori://fixture/kikan-alias@ to @mori://fixture/kikan@, knows no
-- @mori://fixture/unknown@, and can be switched into an outage.
module Main (main) where

import Control.Concurrent.Async (concurrently)
import Control.Monad (forM_)
import Data.Aeson (FromJSON, decode, eitherDecode, object, (.=))
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.ByteString.Lazy.Char8 qualified as LazyChar
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.KindID qualified as KindID
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Effectful (Eff)
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication
import Hanmoto.Api.Result (Outcome (..), Problem (..))
import Hanmoto.Client (publicationClient)
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Identity (PublicationId)
import Hanmoto.Publication.Manifest (defaultManifestLimits, digestText, hashBytes)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Publication.Store (rebuildPublicationProjection)
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management (DatabaseEffects, Management (..), storedAssociation)
import Hanmoto.Server.Mori (MoriProjects (..), ProjectResolution (..), bindMori, resolutionFromReply)
import Hasql.Connection.Settings qualified as Settings
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Kiroku.Store.Error (StoreError)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Network.HTTP.Client qualified as HTTP
import System.Environment (lookupEnv)

import Network.Wai.Handler.Warp (testWithApplication)
import Relay.Pagination (Connection (..), Edge (..))
import Relay.Pagination.Servant (forwardPage)
import Servant.Client (BaseUrl (..), ClientM, Scheme (..), mkClientEnv, runClientM)
import Servant.Health (ProbeVerdict (..))
import Servant.Types.SourceT (source)
import System.Environment (getEnvironment)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (env), proc, readCreateProcessWithExitCode)
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main = do
  live <- lookupEnv "HANMOTO_TEST_MORI_URL"
  withHanmotoSuite $ \fixture ->
    defaultMain
      $ testGroup
        "project associations"
      $ [testCase "a running Mori normalizes registered projects and rejects unknown ones" (liveMori url) | Just url <- [live]]
        <> [ testCase "Mori replies map to canonical, unknown, malformed and unavailable" moriReplies,
             testCase "associations normalize, stay unique, survive a Mori outage and back discussion lookup" $
               withFreshResourceStoresSameDatabaseWithConnection fixture $ \connection ((_, StoreRunner runStore), _) ->
                 withSystemTempDirectory "hanmoto-associations" $ \root ->
                   exerciseAssociations (Settings.connectionString connection) root runStore
           ]

-- | Run with HANMOTO_TEST_MORI_URL naming a Mori API that registers mori://shinzui/kikan.
liveMori :: String -> IO ()
liveMori url = do
  manager <- newManager defaultManagerSettings
  endpoint <- HTTP.parseRequest url
  let mori = bindMori manager endpoint
  mori.normalizeProject "mori://shinzui/kikan" >>= (@?= ProjectCanonical "mori://shinzui/kikan")
  mori.normalizeProject "mori://shinzui/hanmoto-unregistered-fixture" >>= (@?= ProjectUnknown)
  mori.normalizeProject "mori://shinzui/kikan/docs/architecture-atlas" >>= (@?= ProjectMalformed)
  closed <- HTTP.parseRequest "http://127.0.0.1:9"
  (bindMori manager closed).normalizeProject "mori://shinzui/kikan" >>= (@?= ProjectUnavailable)

moriReplies :: IO ()
moriReplies = do
  -- The shape of Mori's ResolveSuccessDto for a project alias.
  let resolved kind ref =
        Just $
          object
            [ "status" .= ("resolved" :: Text),
              "uri" .= ("mori://shinzui/kikan-alias" :: Text),
              "canonical_uri" .= ref,
              "artifact_kind" .= (kind :: Text),
              "project" .= object ["ref" .= ref, "namespace" .= ("shinzui" :: Text), "name" .= ("kikan" :: Text)],
              "alias_of" .= object ["ref" .= ("mori://shinzui/kikan-alias" :: Text), "namespace" .= ("shinzui" :: Text), "name" .= ("kikan-alias" :: Text)]
            ]
  resolutionFromReply 200 (resolved "project" ("mori://shinzui/kikan" :: Text)) @?= ProjectCanonical "mori://shinzui/kikan"
  resolutionFromReply 200 (resolved "doc" ("mori://shinzui/kikan" :: Text)) @?= ProjectMalformed
  resolutionFromReply 200 (resolved "project" ("mori://shinzui/kikan/docs/x" :: Text)) @?= ProjectMalformed
  resolutionFromReply 404 Nothing @?= ProjectUnknown
  resolutionFromReply 400 Nothing @?= ProjectMalformed
  resolutionFromReply 503 Nothing @?= ProjectUnavailable
  resolutionFromReply 200 Nothing @?= ProjectUnavailable

exerciseAssociations :: Settings.Settings -> FilePath -> (forall a. Eff DatabaseEffects a -> IO (Either StoreError a)) -> IO ()
exerciseAssociations database root runStore = do
  roles <- newIORef Map.empty
  publishers <- newIORef (Map.fromList [("mori://fixture/kikan", Set.fromList [agent, owner, outsider]), ("mori://fixture/other", Set.fromList [owner])])
  moriDown <- newIORef False
  moriCalls <- newIORef (0 :: Int)
  let publisher = Publisher (filesystemReader root) (filesystemWriter root) database defaultManifestLimits 100_000
      mori = MoriProjects $ \reference -> do
        atomicModifyIORef' moriCalls (\count -> (count + 1, ()))
        down <- readIORef moriDown
        pure $
          if down
            then ProjectUnavailable
            else case reference of
              "mori://fixture/kikan" -> ProjectCanonical "mori://fixture/kikan"
              "mori://fixture/kikan-alias" -> ProjectCanonical "mori://fixture/kikan"
              "mori://fixture/other" -> ProjectCanonical "mori://fixture/other"
              _ -> ProjectUnknown
      settings = Management (fixtureAuthority roles publishers) publisher runStore "https://shell.fixture" Nothing Nothing Nothing (storedAssociation runStore) [] mori
  testWithApplication (mkAppWithManagement settings (pure Healthy) (pure Healthy)) $ \port -> do
    manager <- newManager defaultManagerSettings
    let environment = mkClientEnv manager (BaseUrl Http "127.0.0.1" port "")
        call :: ClientM a -> IO a
        call request = runClientM request environment >>= either (assertFailure . show) pure
        create token title = do
          identity <- KindID.genKindID @"pub"
          _ <- call ((api identity).create token Nothing (Just ("create:" <> title)) (PublicationDraft title Nothing)) >>= success
          pure identity
        stage token identity key contents = do
          let digest = digestText (hashBytes (Lazy.fromStrict contents))
              draft = ManifestDraft Nothing [ManifestEntry "index.html" digest (fromIntegral (Bytes.length contents)) "text/html"]
              routes = api identity
          prepared <- call (routes.prepare token Nothing (Just key) draft) >>= success
          forM_ prepared.missing $ \missing ->
            call (routes.upload prepared.uploadId missing token Nothing (Just key) (source [UploadBytes contents])) >>= success
          pure prepared.uploadId
        publishStaged token identity key upload association =
          call ((api identity).publish token Nothing (Just key) (PublishRequest upload Nothing Nothing True association)) >>= success
        publish token identity key contents association = do
          upload <- stage token identity key contents
          publishStaged token identity key upload association
        associate token identity key project slug = call ((api identity).associate token Nothing (Just key) (AssociationRequest project slug))
        dissociate token identity key = call ((api identity).dissociate token Nothing (Just key))

    -- An agent publishes as an editor and associates its own explainer through an alias.
    explainer <- create agentToken "Explainer"
    first <- publish agentToken explainer "first" "<p>Cross-team initiatives</p>" (Just (AssociationRequest "mori://fixture/kikan-alias" "cross-team-initiatives"))
    first.associationFailure @?= Nothing
    first.association @?= Just (AssociationView "mori://fixture/kikan" "cross-team-initiatives" "mori://fixture/kikan/publications/cross-team-initiatives")
    first.moriUri @?= Just "mori://fixture/kikan/publications/cross-team-initiatives/revisions/1"
    readIORef roles >>= \grants -> Set.fromList (Map.findWithDefault [] explainer grants) @?= Set.fromList [(agent, Auth.Editor), (owner, Auth.Owner)]

    -- Both spellings converge on one canonical project, so the slug collides.
    other <- create ownerToken "Other"
    associate ownerToken other "collide-canonical" "mori://fixture/kikan" "cross-team-initiatives" >>= assertProblem "slug_taken"
    associate ownerToken other "collide-alias" "mori://fixture/kikan-alias" "cross-team-initiatives" >>= assertProblem "slug_taken"
    associate ownerToken other "unknown" "mori://fixture/unknown" "report" >>= assertProblem "project_unknown"
    associate ownerToken other "malformed" "https://fixture/kikan" "report" >>= assertProblem "project"
    associate ownerToken other "bad-slug" "mori://fixture/kikan" "Not A Slug" >>= assertProblem "slug"
    associate ownerToken other "double-hyphen" "mori://fixture/kikan" "a--b" >>= assertProblem "slug"

    -- Publish rights on the project are required, and a project publisher still needs publish rights on the publication.
    associate outsiderToken other "outsider" "mori://fixture/kikan" "outsider" >>= assertProblem "permission_denied"
    associate agentToken other "not-editor" "mori://fixture/kikan" "agent-other" >>= assertProblem "permission_denied"
    noProject <- create agentToken "No project rights"
    associate agentToken noProject "other-project" "mori://fixture/other" "agent" >>= assertProblem "permission_denied"

    -- An editor cannot move or dissociate an associated publication. A manager can.
    associate agentToken explainer "agent-move" "mori://fixture/kikan" "renamed" >>= assertProblem "permission_denied"
    dissociate agentToken explainer "agent-dissociate" >>= assertProblem "permission_denied"
    -- Repeating the stored association is a no-op that needs neither Mori nor manage rights.
    callsBefore <- readIORef moriCalls
    repeated <- associate agentToken explainer "agent-repeat" "mori://fixture/kikan" "cross-team-initiatives" >>= success
    repeated.changed @?= False
    readIORef moriCalls >>= (@?= callsBefore)
    moved <- associate ownerToken explainer "owner-move" "mori://fixture/kikan" "initiatives" >>= success
    moved @?= AssociationResult (KindID.toText explainer) (Just (AssociationView "mori://fixture/kikan" "initiatives" "mori://fixture/kikan/publications/initiatives")) True
    associate ownerToken explainer "owner-move" "mori://fixture/kikan" "initiatives" >>= (@?= Success moved)
    -- The freed slug is available to another publication.
    _ <- associate ownerToken other "take-freed" "mori://fixture/kikan" "cross-team-initiatives" >>= success

    -- Two concurrent associations of one slug produce one winner.
    forM_ [1 :: Int .. 5] $ \round' -> do
      left <- create ownerToken ("Left " <> Text.pack (show round'))
      right <- create ownerToken ("Right " <> Text.pack (show round'))
      let slug = "race-" <> Text.pack (show round')
      (a, b) <- concurrently (associate ownerToken left "race" "mori://fixture/kikan" slug) (associate ownerToken right "race" "mori://fixture/kikan-alias" slug)
      let codes = map outcomeCode [a, b]
      assertBool ("one winner and one slug_taken, got " <> show codes) (Set.fromList codes == Set.fromList ["ok", "slug_taken"])

    -- During a Mori outage an unassociated publish succeeds and an explicit association fails visibly.
    plain <- create ownerToken "Plain"
    writeIORef moriDown True
    unassociated <- publish ownerToken plain "plain" "<p>Plain</p>" Nothing
    unassociated.moriUri @?= Nothing
    unassociated.association @?= Nothing
    unassociated.associationFailure @?= Nothing
    outage <- create ownerToken "Outage"
    outageUpload <- stage ownerToken outage "outage" "<p>Outage</p>"
    failed <- publishStaged ownerToken outage "outage" outageUpload (Just (AssociationRequest "mori://fixture/kikan" "outage-report"))
    failed.changed @?= True
    failed.moriUri @?= Nothing
    case failed.associationFailure of
      Just failure -> do
        failure.problem.code @?= "reference_unavailable"
        failure.problem.retryable @?= True
      Nothing -> assertFailure "Expected an association failure beside the published revision"
    -- The revision stayed published.
    current <- call ((api outage).current ownerToken Nothing) >>= success
    current.revision @?= failed.revision
    writeIORef moriDown False
    -- Repeating the publish request with its key replays the revision and completes the association.
    retried <- publishStaged ownerToken outage "outage" outageUpload (Just (AssociationRequest "mori://fixture/kikan" "outage-report"))
    retried.revision @?= failed.revision
    retried.associationFailure @?= Nothing
    retried.moriUri @?= Just ("mori://fixture/kikan/publications/outage-report/revisions/" <> Text.pack (show failed.sequence))
    -- The reported key retries the association alone and replays its result.
    retryKey <- maybe (assertFailure "missing retry key") (pure . (.operationKey)) failed.associationFailure
    replayed <- associate ownerToken outage retryKey "mori://fixture/kikan" "outage-report" >>= success
    replayed.association @?= retried.association
    -- A later publish of an associated publication carries its pinned URI without calling Mori.
    writeIORef moriDown True
    later <- publish ownerToken outage "outage-2" "<p>Outage, revised</p>" Nothing
    later.moriUri @?= Just ("mori://fixture/kikan/publications/outage-report/revisions/" <> Text.pack (show later.sequence))
    writeIORef moriDown False

    -- The production discussion lookup reads the projection and still requires view authority.
    let reference = "mori://fixture/kikan/publications/initiatives"
    discussion <- call ((api explainer).discussionSource ownerToken Nothing reference Nothing Nothing) >>= success
    discussion.canonicalRef @?= reference
    call ((api explainer).discussionSource ownerToken Nothing "mori://fixture/kikan/publications/cross-team-initiatives" Nothing Nothing) >>= assertProblem "reference_unresolved"
    call ((api plain).discussionSource ownerToken Nothing "mori://fixture/kikan/publications/plain" Nothing Nothing) >>= assertProblem "reference_unresolved"
    call ((api explainer).discussionSource outsiderToken Nothing reference Nothing Nothing) >>= assertProblem "reference_unresolved"

    -- Detail and activity show the association. Projection rebuild keeps it.
    detail <- call ((api explainer).detail ownerToken Nothing) >>= success
    detail.summary.association @?= moved.association
    _ <- runStore (rebuildPublicationProjection explainer) >>= either (assertFailure . show) (either (assertFailure . show) pure)
    rebuilt <- call ((api explainer).detail ownerToken Nothing) >>= success
    rebuilt.summary.association @?= moved.association
    removed <- dissociate ownerToken explainer "owner-dissociate" >>= success
    removed @?= AssociationResult (KindID.toText explainer) Nothing True
    dissociate ownerToken explainer "owner-dissociate-again" >>= success >>= \again -> again.changed @?= False
    call ((api explainer).discussionSource ownerToken Nothing reference Nothing Nothing) >>= assertProblem "reference_unresolved"
    entries <- call ((api explainer).activity ownerToken Nothing (forwardPage 100 Nothing) [ActivityKindParam "associated", ActivityKindParam "dissociated"]) >>= pageSuccess
    map (\edge -> (edge.node.kind, edge.node.slug)) entries.edges
      @?= [ (wireKind "dissociated", Just "initiatives"),
            (wireKind "associated", Just "initiatives"),
            (wireKind "associated", Just "cross-team-initiatives")
          ]

    -- Erasure removes the association and frees its slug.
    _ <- call ((api other).erase ownerToken Nothing (Just "erase-other")) >>= success
    reused <- create ownerToken "Reused"
    _ <- associate ownerToken reused "reuse" "mori://fixture/kikan" "cross-team-initiatives" >>= success

    -- The CLI publishes and associates in one command and recovers from a Mori outage.
    withSystemTempDirectory "hanmoto-association-cli" $ \input -> do
      inherited <- getEnvironment
      let tokenFile = input </> "token"
          page = input </> "explainer.html"
          cliEnvironment = filter ((`notElem` ["HANMOTO_ENDPOINT", "HANMOTO_TOKEN", "HANMOTO_TOKEN_FILE"]) . fst) inherited
          cli args = readCreateProcessWithExitCode ((proc "hanmoto" (["--endpoint", "http://127.0.0.1:" <> show port, "--token-file", tokenFile] <> args)) {env = Just cliEnvironment}) ""
          decodeOut :: (FromJSON a) => String -> IO a
          decodeOut = either assertFailure pure . eitherDecode . LazyChar.pack
      Bytes.writeFile tokenFile "agent\n"
      Bytes.writeFile page "<p>An agent explainer</p>"
      (published, out, err) <- cli ["publish", page, "--title", "CLI explainer", "--project", "mori://fixture/kikan-alias", "--slug", "cli-explainer"]
      (published, err) @?= (ExitSuccess, "")
      result <- decodeOut out
      (result :: PublishResult).moriUri @?= Just "mori://fixture/kikan/publications/cli-explainer/revisions/1"
      writeIORef moriDown True
      (failedExit, failedOut, _) <- cli ["publish", page, "--title", "CLI outage", "--project", "mori://fixture/kikan", "--slug", "cli-outage"]
      failedExit @?= ExitFailure 1
      failedPublish <- decodeOut failedOut
      (failedPublish :: PublishResult).moriUri @?= Nothing
      retry <- maybe (assertFailure "Expected a reported association failure") pure failedPublish.associationFailure
      retry.problem.code @?= "reference_unavailable"
      writeIORef moriDown False
      let target = ["--publication", Text.unpack failedPublish.publication]
      (associatedExit, associatedOut, _) <- cli (["associate", "--project", "mori://fixture/kikan", "--slug", "cli-outage", "--operation-key", Text.unpack retry.operationKey] <> target)
      associatedExit @?= ExitSuccess
      associated <- decodeOut associatedOut
      (associated :: AssociationResult).association @?= Just (AssociationView "mori://fixture/kikan" "cli-outage" "mori://fixture/kikan/publications/cli-outage")
      -- The agent is an editor, so dissociation needs the owner.
      (deniedExit, _, deniedErr) <- cli (["dissociate"] <> target)
      deniedExit @?= ExitFailure 1
      denied <- decodeOut deniedErr
      (denied :: Problem).code @?= "permission_denied"
      Bytes.writeFile tokenFile "owner\n"
      (dissociatedExit, dissociatedOut, _) <- cli (["dissociate"] <> target)
      dissociatedExit @?= ExitSuccess
      dissociated <- decodeOut dissociatedOut
      (dissociated :: AssociationResult).association @?= Nothing
  where
    api = publicationClient . KindID.toText
    wireKind :: Lazy.ByteString -> ActivityKindWire
    wireKind name = case decode ("\"" <> name <> "\"") of
      Just kind -> kind
      Nothing -> error "unknown activity kind"

agent, owner, outsider :: Auth.Subject
agent = Auth.AgentSubject "agent"
owner = Auth.PersonSubject "owner"
outsider = Auth.PersonSubject "outsider"

agentToken, ownerToken, outsiderToken :: Maybe Text
agentToken = Just "Bearer agent"
ownerToken = Just "Bearer owner"
outsiderToken = Just "Bearer outsider"

fixtureAuthority :: IORef (Map.Map PublicationId [(Auth.Subject, Auth.Relation)]) -> IORef (Map.Map Text (Set.Set Auth.Subject)) -> Auth.Authority
fixtureAuthority roles publishers =
  Auth.unavailableAuthority
    { Auth.authenticate = \case
        "agent" -> pure (Right (Auth.Principal agent (Auth.Agent (Just owner)) (Just "agent-session")))
        "owner" -> pure (Right (Auth.Principal owner Auth.Person Nothing))
        "outsider" -> pure (Right (Auth.Principal outsider Auth.Person Nothing))
        _ -> pure (Left Auth.InvalidCredentials),
      Auth.verifyProof = \_ _ _ -> pure (Left Auth.InvalidCredentials),
      Auth.check = \principal permission resource -> do
        allowed <- decide principal permission resource
        pure (if allowed then Right () else Left Auth.Denied),
      Auth.checkMany = \principal pairs -> Right <$> traverse (uncurry (decide principal)) pairs,
      Auth.changeRelations = \publication _ changes -> do
        atomicModifyIORef' roles (\current -> (Map.alter (Just . apply changes . maybe [] id) publication current, ()))
        pure (Right ()),
      Auth.holdsDirectly = \principal permission publication -> Right <$> decide principal permission (Auth.ExistingPublication publication)
    }
  where
    decide principal permission = \case
      Auth.NewPublication _ -> pure (permission == Auth.Create)
      Auth.DeploymentPolicy -> pure (permission == Auth.Create)
      Auth.Project project -> do
        allowed <- Map.findWithDefault Set.empty project <$> readIORef publishers
        pure (permission == Auth.PublishInto && Set.member principal.subject allowed)
      Auth.ExistingPublication publication -> do
        held <- Map.findWithDefault [] publication <$> readIORef roles
        let accepted = case permission of
              Auth.View -> [Auth.Owner, Auth.Manager, Auth.Editor, Auth.Commenter, Auth.Viewer]
              Auth.ViewHistory -> [Auth.Owner, Auth.Manager, Auth.Editor]
              Auth.Publish -> [Auth.Owner, Auth.Manager, Auth.Editor]
              Auth.Manage -> [Auth.Owner, Auth.Manager]
              Auth.Erase -> [Auth.Owner]
              Auth.Own -> [Auth.Owner]
              _ -> []
        pure (any (\(subject, role) -> subject == principal.subject && role `elem` accepted) held)
    apply changes held = Set.toList (foldl update (Set.fromList held) changes)
    update current (Auth.PutRelation subject relation) = Set.insert (subject, relation) current
    update current (Auth.RemoveRelation subject relation) = Set.delete (subject, relation) current
    update current Auth.LinkPolicy = current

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
pageSuccess (PageOk value) = pure value
pageSuccess _ = assertFailure "expected a successful page"
