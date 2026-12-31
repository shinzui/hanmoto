module CliAcceptance (exerciseCli) where

import Control.Monad (forM_)
import Data.Aeson (FromJSON, Value (..), eitherDecode)
import Data.Aeson.KeyMap qualified as KM
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy.Char8 qualified as Lazy
import Data.KindID qualified as KindID
import Data.Text qualified as Text
import Hanmoto.Administration.Api qualified as Admin
import Hanmoto.Api.Publication (MutationResult (..), PublicationSummary (..), PublishResult (..), RevisionView (..))
import Hanmoto.Api.Publication qualified as P
import Hanmoto.Api.Result (Problem (..))
import Hanmoto.Collection.Activity qualified as CA
import Hanmoto.Collection.Api qualified as C
import System.Directory (createDirectory, createFileLink)
import System.Environment (getEnvironment)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (IOMode (WriteMode), hSetFileSize, withBinaryFile)
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (..), proc, readCreateProcessWithExitCode)
import Test.Tasty.HUnit (assertBool, assertFailure, (@?=))

exerciseCli :: Int -> (Text.Text -> IO [P.RoleChangeView]) -> (PublishResult -> IO ()) -> IO ()
exerciseCli port readChanges grantManager = withSystemTempDirectory "hanmoto-cli-input" $ \root -> do
  inherited <- getEnvironment
  let tokenFile = root </> "token"
      endpoint = "http://127.0.0.1:" <> show port
      file = root </> "report.html"
      bundle = root </> "directory"
      environment =
        [("HANMOTO_ENDPOINT", "http://127.0.0.1:1"), ("HANMOTO_TOKEN", "incorrect"), ("HANMOTO_TOKEN_FILE", root </> "wrong-token")]
          <> filter ((`notElem` ["HANMOTO_ENDPOINT", "HANMOTO_TOKEN", "HANMOTO_TOKEN_FILE"]) . fst) inherited
      memberToken = root </> "member-token"
      runAs :: FilePath -> [String] -> IO (ExitCode, String, String)
      runAs credentials args = readCreateProcessWithExitCode ((proc "hanmoto" (["--endpoint", endpoint, "--token-file", credentials] ++ args)) {env = Just environment}) ""
      run = runAs tokenFile
      successAs :: (FromJSON a) => FilePath -> [String] -> IO a
      successAs credentials args = do
        (exit, stdout, stderr) <- runAs credentials args
        unlessSuccess exit stderr
        stderr @?= ""
        decode stdout
      success :: (FromJSON a) => [String] -> IO a
      success = successAs tokenFile
      listed = map (\(summary :: PublicationSummary) -> (summary.publication, summary.title))
      ownerToken = root </> "owner-token"
      refused who args expected hint = do
        (status, out, err) <- runAs who args
        status @?= ExitFailure 1
        out @?= ""
        fields <- decode err
        KM.lookup "code" fields @?= Just (String expected)
        case KM.lookup "guidance" fields of
          Just (String guidance) -> assertBool err (Text.isInfixOf hint guidance)
          _ -> hint @?= ""
      usage args hint = do
        (status, out, err) <- run args
        status @?= ExitFailure 2
        out @?= ""
        assertBool err (Text.isInfixOf hint (Text.pack err))
  Bytes.writeFile memberToken "member\n"
  Bytes.writeFile ownerToken "owner\n"
  Bytes.writeFile tokenFile "agent\n"
  Bytes.writeFile file "<p>Single file</p>"
  first <- success ["publish", file, "--title", "CLI report", "--expected-current", "none"]
  first.sequence @?= 1
  assertBool "versioned shell URL" ("https://shell.fixture/publications/" `Text.isPrefixOf` first.viewerUrl)
  let publication = Text.unpack first.publication
      firstRevision = Text.unpack first.revision
      existing = ["--publication", publication]
  grantManager first
  let role action who name = ["roles", action, "--principal", who, "--role", name] ++ existing
      grant = role "grant" "member" "viewer" ++ ["--operation-key", "cli-role-retry"]
      roles = ["roles", "list"] ++ existing
      viewers name = success (roles ++ ["--role", name])
      viewer = P.RoleAssignment "member" P.PersonKind P.ViewerRole
      agentEditor = P.RoleAssignment "operator" P.AgentKind P.EditorRole
      ownerRole name = P.RoleAssignment name P.PersonKind P.OwnerRole
  forM_ ["viewer", "VIEWER"] $ \name -> do
    result <- success grant
    (result :: MutationResult).publication @?= first.publication
    viewers name >>= (@?= [viewer])
  readChanges first.publication >>= (@?= [P.RoleChangeView "member" "viewer" True])
  refused tokenFile (role "grant" "member" "editor" ++ ["--operation-key", "cli-role-retry"]) "operation_key_conflict" ""
  let expected = [ownerRole "owner", P.RoleAssignment "operator" P.AgentKind P.ManagerRole, agentEditor, viewer]
  success roles >>= (@?= expected)
  refused memberToken (role "grant" "owner" "editor") "permission_denied" "manage authority"
  refused tokenFile (role "grant" "stranger" "viewer") "permission_denied" "member of this deployment. An operator can check with hanmoto members check"
  success roles >>= (@?= expected)
  usage (role "grant" "member" "owner") ""
  refused tokenFile ["roles", "list", "--publication", "not-an-id"] "cli_error" ""
  _ <- success @MutationResult (role "revoke" "member" "viewer")
  viewers "viewer" >>= (@?= ([] :: [P.RoleAssignment]))

  let administratorToken = root </> "administrator-token"
  Bytes.writeFile administratorToken "administrator\n"
  person <- KindID.toText <$> KindID.genKindID @"user"
  let enroll ids = ["members", "add"] ++ ids
      newcomer = Text.unpack person
      outcomes (enrollment :: Admin.EnrollmentResult) = [(entry.subject, entry.outcome) | entry <- enrollment.results]
  refused memberToken (enroll [newcomer]) "permission_denied" ""
  refused memberToken ["members", "check", newcomer] "permission_denied" ""
  successAs administratorToken ["members", "check", newcomer] >>= (@?= Admin.MemberAccessView person False False False)
  (partial, enrolledOut, enrolledErr) <- runAs administratorToken (enroll [newcomer, "not-a-user"])
  partial @?= ExitFailure 1
  enrolledErr @?= ""
  outcomes <$> decode enrolledOut >>= (@?= [(person, Admin.Enrolled), ("not-a-user", Admin.InvalidSubject)])
  outcomes <$> successAs administratorToken (enroll [newcomer]) >>= (@?= [(person, Admin.AlreadyMember)])
  successAs administratorToken ["members", "check", newcomer] >>= (@?= Admin.MemberAccessView person True True False)
  refused administratorToken ["members", "check", "not-a-user"] "member" ""
  usage (enroll (replicate 101 newcomer)) "at most 100"

  let member = successAs @C.CollectionResult memberToken . ("collection" :)
      create = ["create", "--title", "Board reviews", "--description", "Quarterly packs", "--operation-key", "create-board"]
      showGroup who c = successAs @C.CollectionDetail who ["collection", "show", c]
      groupList who flags = successAs @[C.CollectionSummary] who (["collection", "list"] ++ flags)
      editGrant c = ["roles", "grant", c, "--principal", "operator", "--role", "editor"]
  board <- member create
  let c = Text.unpack board.collection
      present who flags expectedPresence = do
        rows <- groupList who flags
        any (\r -> r.collection == board.collection && r.title == "Board reviews") rows @?= expectedPresence
      showBoard = showGroup memberToken c
  assertBool "created collection" (board.changed && Text.isPrefixOf "col_" board.collection)
  member (create ++ ["--collection", c]) >>= (@?= board)
  refused memberToken ["collection", "create", "--collection", "bad", "--title", "X"] "cli_error" ""
  present memberToken [] True
  present memberToken ["--relation", "owned"] True
  present memberToken ["--relation", "granted"] True
  present administratorToken [] True
  present administratorToken ["--relation", "granted"] False
  present tokenFile [] False
  refused tokenFile ["collection", "show", c] "collection_unavailable" ""
  initial <- showBoard
  initial.summary.publicationCount @?= 0
  assertBool "can manage" (elem "manage" initial.capabilities)
  let rename = ["rename", c, "--title", "Board packs"]
  _ <- member rename
  renamed <- showBoard
  renamed.summary.title @?= "Board packs"
  renamed.summary.description @?= Just "Quarterly packs"
  _ <- member (rename ++ ["--description", ""])
  cleared <- showBoard
  cleared.summary.description @?= Nothing
  _ <- member (editGrant c)
  successAs memberToken ["collection", "roles", "list", c] >>= (@?= [ownerRole "member", agentEditor])
  shared <- groupList tokenFile []
  assertBool "collection shared" (any (\r -> r.collection == board.collection) shared)
  refused tokenFile ["collection", "roles", "grant", c, "--principal", "owner", "--role", "viewer"] "permission_denied" "manage authority on this collection"
  refused memberToken ["collection", "roles", "grant", c, "--principal", "stranger", "--role", "viewer"] "permission_denied" "member of this deployment"
  events <- successAs @[C.CollectionActivityEntry] memberToken ["collection", "activity", c]
  map (.kind) events @?= map C.CollectionActivityKindWire [CA.CollectionRoleChanged, CA.CollectionRenamed, CA.CollectionRenamed, CA.CollectionCreated]
  _ <- member ["transfer", c, "--owner", "owner"]
  transferred <- showGroup ownerToken c
  transferred.summary.owner @?= "owner"
  _ <- successAs @C.CollectionResult ownerToken ["collection", "delete", c]
  refused ownerToken ["collection", "show", c] "collection_unavailable" ""

  secondGroup <- member ["create", "--title", "Shared"]
  let dest = Text.unpack secondGroup.collection
      option = ["--collection", dest]
      contents = successAs @[PublicationSummary] memberToken ("list" : option)
      add = ["collection", "add", dest] ++ existing
  _ <- member (editGrant dest)
  created <- success @PublishResult (["publish", file, "--title", "Collected"] ++ option)
  rows <- contents
  map (\r -> (r.publication, r.collection)) rows @?= [(created.publication, Just (P.CollectionRef secondGroup.collection (Just "Shared")))]
  let via = ["roles", "list", "--publication", Text.unpack created.publication, "--inherited"]
  successAs memberToken via >>= (@?= [ownerRole "member", agentEditor])
  successAs @[P.RoleAssignment] memberToken (via ++ ["--role", "viewer"]) >>= (@?= [])
  usage (["publish", file] ++ existing ++ option) "hanmoto collection add"
  initialHistory <- success @[RevisionView] ("revisions" : existing)
  map (.revision) initialHistory @?= [first.revision]
  refused memberToken add "permission_denied" "manage authority on this publication"
  success add >>= (@?= P.MembershipResult first.publication (Just secondGroup.collection) True)
  length <$> contents >>= (@?= 2)
  success (["collection", "remove"] ++ existing) >>= (@?= P.MembershipResult first.publication Nothing True)
  contents >>= (@?= rows)
  refused tokenFile (roles ++ ["--inherited"]) "collection_unavailable" ""
  third <- member ["create", "--title", "Empty"]
  refused tokenFile ["publish", file, "--title", "Refused", "--collection", Text.unpack third.collection] "collection_unavailable" "can see"
  success @[PublicationSummary] ["list", "--query", "Refused"] >>= (@?= [])
  identical <- success (["publish", file] ++ existing)
  (identical :: PublishResult).revision @?= first.revision
  identical.changed @?= False

  createDirectory bundle
  Bytes.writeFile (bundle </> "index.html") "<link rel=stylesheet href=report.css><p>Directory version</p>"
  Bytes.writeFile (bundle </> "report.css") "p { color: blue }"
  second <- success (["publish", bundle, "--message", "Directory", "--expected-current", firstRevision] ++ existing)
  (second :: PublishResult).sequence @?= 2
  let secondRevision = Text.unpack second.revision
  (failed, out, err) <- run (["current", "set", firstRevision, "--expected-current", firstRevision] ++ existing)
  failed @?= ExitFailure 1
  out @?= ""
  problem <- decode err
  (problem :: Problem).actualCurrent @?= Just second.revision
  problem.code @?= "current_conflict"
  changed <- success (["current", "set", firstRevision, "--expected-current", secondRevision] ++ existing)
  (changed :: MutationResult).current @?= Just first.revision
  history <- success (["revisions"] ++ existing)
  map (\(revision :: RevisionView) -> revision.revision) history @?= [second.revision, first.revision]
  labelled <- success (["revisions", "--label", "reviewed"] ++ existing)
  (labelled :: RevisionView).revision @?= first.revision
  Bytes.writeFile file "<p>Draft for review</p>"
  draft <- success (["publish", file, "--no-set-current"] ++ existing)
  (draft :: PublishResult).current @?= Just first.revision

  -- A person's own page, on which the agent holds no role, must never be listed to the agent.
  let memberFile = root </> "member.html"
  Bytes.writeFile memberFile "<p>Member notes</p>"
  memberPage <- successAs memberToken ["publish", memberFile, "--title", "Member notes", "--expected-current", "none"]
  visible <- listed <$> success ["list"]
  assertBool "list shows the CLI publication" ((first.publication, "CLI report") `elem` visible)
  assertBool "list hides a publication the caller cannot view" ((memberPage :: PublishResult).publication `notElem` map fst visible)
  queried <- listed <$> success ["list", "--query", "CLI report"]
  queried @?= [(first.publication, "CLI report")]
  editable <- listed <$> success ["list", "--relation", "editable"]
  assertBool "editable listing includes the CLI publication" ((first.publication, "CLI report") `elem` editable)
  archived <- listed <$> success ["list", "--status", "archived"]
  assertBool "archived listing excludes the active publication" (first.publication `notElem` map fst archived)
  owned <- listed <$> successAs memberToken ["list", "--relation", "owned"]
  assertBool "the person lists their own page" ((memberPage.publication, "Member notes") `elem` owned)
  assertBool "the person does not own the agent's page" (first.publication `notElem` map fst owned)
  let memberPageListed who filters =
        elem (memberPage.publication, "Member notes") . listed <$> successAs who ("list" : filters)
  memberPageListed memberToken ["--relation", "granted"] >>= (@?= True)
  memberPageListed administratorToken [] >>= (@?= True)
  memberPageListed administratorToken ["--relation", "granted"] >>= (@?= False)
  (invalidStatus, invalidOut, _) <- run ["list", "--relation", "nonsense"]
  invalidStatus @?= ExitFailure 2
  invalidOut @?= ""

  createFileLink file (bundle </> "external.html")
  (escapeStatus, escapeOut, escapeError) <- run (["publish", bundle] ++ existing)
  escapeStatus @?= ExitFailure 1
  escapeOut @?= ""
  assertBool "reject escaping symlink locally" ("escapes the input directory" `Text.isInfixOf` Text.pack escapeError)
  let tooLarge = root </> "too-large.html"
  withBinaryFile tooLarge WriteMode (\handle -> hSetFileSize handle 25_000_001)
  (limitStatus, limitOut, limitError) <- run (["publish", tooLarge] ++ existing)
  limitStatus @?= ExitFailure 1
  limitOut @?= ""
  assertBool "size failure names the limit" ("max_file_bytes" `Text.isInfixOf` Text.pack limitError)
  where
    unlessSuccess ExitSuccess _ = pure ()
    unlessSuccess status detail = assertFailure (show status <> " " <> detail)
    decode :: (FromJSON a) => String -> IO a
    decode = either assertFailure pure . eitherDecode . Lazy.pack
