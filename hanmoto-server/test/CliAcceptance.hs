module CliAcceptance (exerciseCli) where

import Data.Aeson (FromJSON, eitherDecode)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy.Char8 qualified as Lazy
import Data.Text qualified as Text
import Hanmoto.Api.Publication (MutationResult (..), PublicationSummary (..), PublishResult (..), RevisionView (..))
import Hanmoto.Api.Result (Problem (..))
import System.Directory (createDirectory, createFileLink)
import System.Environment (getEnvironment)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (IOMode (WriteMode), hSetFileSize, withBinaryFile)
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (..), proc, readCreateProcessWithExitCode)
import Test.Tasty.HUnit (assertBool, assertFailure, (@?=))

exerciseCli :: Int -> (PublishResult -> IO ()) -> IO ()
exerciseCli port grantManager = withSystemTempDirectory "hanmoto-cli-input" $ \root -> do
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
  Bytes.writeFile tokenFile "agent\n"
  Bytes.writeFile file "<p>Single file</p>"
  first <- success ["publish", file, "--title", "CLI report", "--expected-current", "none"]
  first.sequence @?= 1
  assertBool "versioned shell URL" ("https://shell.fixture/publications/" `Text.isPrefixOf` first.viewerUrl)
  let publication = Text.unpack first.publication
      firstRevision = Text.unpack first.revision
      existing = ["--publication", publication]
  grantManager first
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
  Bytes.writeFile memberToken "member\n"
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
