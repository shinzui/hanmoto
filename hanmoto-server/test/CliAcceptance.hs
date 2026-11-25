module CliAcceptance (exerciseCli) where

import Data.Aeson (FromJSON, eitherDecode)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy.Char8 qualified as Lazy
import Data.Text qualified as Text
import Hanmoto.Api.Publication (MutationResult (..), PublishResult (..), RevisionView (..))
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
      run :: [String] -> IO (ExitCode, String, String)
      run args = readCreateProcessWithExitCode ((proc "hanmoto" (["--endpoint", endpoint, "--token-file", tokenFile] ++ args)) {env = Just environment}) ""
      success :: (FromJSON a) => [String] -> IO a
      success args = do
        (exit, stdout, stderr) <- run args
        unlessSuccess exit stderr
        stderr @?= ""
        decode stdout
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
