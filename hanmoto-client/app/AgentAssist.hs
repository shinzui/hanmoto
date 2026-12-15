module AgentAssist (AssistCommand, agentParser, assistCliOptions, handleAssist) where

import Baikai.Agent (AgentRenderError)
import Baikai.Interactive qualified as Interactive
import Baikai.Provider.Claude.Interactive qualified as Claude
import Baikai.Provider.OpenAI.Interactive qualified as Codex
import CliConfig (AssistSettings (..), CliOptions, Override, SetupStatus (..), assistOverrides, configExit, configureAssist, withOverrides)
import Control.Exception (IOException, catch, try)
import Control.Monad (forM_)
import Data.List (isPrefixOf)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Help (topicSummaries)
import Options.Applicative ((<**>))
import Options.Applicative qualified as Options
import Repository (findWorktree, publicationMapping)
import System.Directory (doesFileExist, getCurrentDirectory)
import System.Environment (getEnvironment, unsetEnv)
import System.Exit (exitWith)
import System.IO.Error (isDoesNotExistError)

data AssistCommand = AssistCommand !Bool ![Override] !(Maybe Text)

agentParser :: Options.Parser AssistCommand
agentParser =
  Options.hsubparser $
    Options.command "assist" $
      Options.info (assistParser <**> Options.helper) (Options.progDesc "Preview context or launch a publishing assistant")
  where
    assistParser =
      AssistCommand
        <$> Options.switch (Options.long "debug" <> Options.help "Print the Hanmoto context without starting a provider")
        <*> assistOverrides
        <*> Options.optional (Options.strArgument (Options.metavar "QUESTION" <> Options.help "Optional initial question, quoted as one argument"))

data Workspace = OutsideWorktree | InsideWorktree !Bool

assistCliOptions :: CliOptions -> AssistCommand -> CliOptions
assistCliOptions options (AssistCommand _ overrides _) = withOverrides options overrides

handleAssist :: CliOptions -> AssistCommand -> IO ()
handleAssist options command@(AssistCommand debug _ question) =
  run `catch` \(_ :: IOException) -> configExit 1 "Could not inspect the local Hanmoto environment."
  where
    run = do
      (setup, settings) <- configureAssist (assistCliOptions options command)
      roots <- findWorktree
      workspace <- case roots of
        Nothing -> pure OutsideWorktree
        Just (root, _) -> InsideWorktree <$> doesFileExist (publicationMapping root)
      let context = renderContext setup workspace
      if debug
        then TextIO.putStrLn context
        else launchAssistant settings context (fromMaybe "What would you like to do with Hanmoto?" question)

launchAssistant :: AssistSettings -> Text -> Text -> IO ()
launchAssistant settings context question = do
  directory <- getCurrentDirectory
  let (policy, launch) = case settings.provider of
        Interactive.InteractiveClaude -> (Interactive.ClaudeAllowedTools [], Claude.launchClaudeInteractive Claude.defaultClaudeInteractiveConfig)
        Interactive.InteractiveCodex -> (Interactive.CodexSandbox Interactive.CodexReadOnly Interactive.CodexApprovalOnRequest, Codex.launchCodexInteractive Codex.defaultCodexInteractiveConfig)
      request =
        (Interactive.interactiveLaunchRequest question)
          { Interactive.systemPrompt = Just context,
            Interactive.modelId = settings.model,
            Interactive.workingDir = Just directory,
            Interactive.effort = settings.effort,
            Interactive.safety = policy
          }
  environment <- getEnvironment
  forM_ [key | (key, _) <- environment, "HANMOTO_" `isPrefixOf` key] unsetEnv
  attempted <- try @IOException (launch request)
  finishLaunch (Interactive.renderInteractiveProvider settings.provider) attempted

finishLaunch :: Text -> Either IOException (Either AgentRenderError Interactive.InteractiveLaunchResult) -> IO ()
finishLaunch executable = \case
  Left failure
    | isDoesNotExistError failure ->
        configExit 1 ("Could not start " <> executable <> ". Make sure it is installed and on PATH.")
    | otherwise -> configExit 1 ("Could not start " <> executable <> ".")
  Right (Left _) -> configExit 1 ("Could not start " <> executable <> " with the requested safety policy.")
  Right (Right result) -> exitWith result.exitCode

renderContext :: SetupStatus -> Workspace -> Text
renderContext setup workspace =
  Text.intercalate "\n" $
    [ "# Hanmoto publishing assistant",
      "",
      "Help the user configure Hanmoto, publish and revise HTML, and share it with the intended audience.",
      "",
      "## Local context",
      "",
      "- " <> case setup of
        ProfileSelected -> "The selected server matches a configured profile."
        UnknownProfile -> "The selected server does not match a configured profile."
        DirectEndpoint -> "A direct endpoint was supplied."
        NoServerSelected -> "No server profile is selected.",
      "- " <> case workspace of
        OutsideWorktree -> "Git worktree unavailable in the current directory."
        InsideWorktree False -> "Git worktree detected. No hanmoto.publications.json file was found."
        InsideWorktree True -> "Git worktree detected. The hanmoto.publications.json file is present.",
      "",
      "## Publishing workflow",
      "",
      "- Confirm the deployment and the user's intent before any mutation. Check setup with `hanmoto --check-config`, or `hanmoto --server NAME --check-config` for a named deployment. Place global flags before the command.",
      "- Find visible publications with `hanmoto list --query TEXT`. Check history with `hanmoto revisions --publication PUB` before changing current. Use `--expected-current` to protect against concurrent changes.",
      "- Retry an interrupted tracked publish using the original account, deployment, input and options. After a conflict, review the current revision before choosing a new precondition.",
      "- Share viewer links with members who have access. Guest URLs are bearer secrets and appear only once in the create response. Keep guest URLs and credentials out of chat, logs and examples.",
      "",
      "## Offline guides",
      ""
    ]
      <> ["- `hanmoto help " <> name <> "` (" <> summary <> ")" | (name, summary) <- topicSummaries]
