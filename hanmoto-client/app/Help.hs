{-# LANGUAGE TemplateHaskell #-}

module Help (HelpCommand, helpCommandParser, handleHelpCommand, topicSummaries) where

import CliConfig (configExit)
import Control.Applicative ((<|>))
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.Char (isSpace, isUpper)
import Data.FileEmbed (embedFile, makeRelativeToProject)
import Data.List (find)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Text.IO qualified as TextIO
import Options.Applicative qualified as Options
import System.Console.Terminal.Size qualified as Terminal
import System.IO (hIsTerminalDevice, stdout)
import Text.Read (readMaybe)

data Topic = Topic
  { name :: !Text,
    summary :: !Text,
    content :: !ByteString
  }

topics :: [Topic]
topics =
  [ Topic "config" "Configure a server and sign in" $(makeRelativeToProject "help/config.md" >>= embedFile),
    Topic "publish" "Publish a file or directory and find existing publications" $(makeRelativeToProject "help/publish.md" >>= embedFile),
    Topic "revisions" "Review, retry and promote revisions safely" $(makeRelativeToProject "help/revisions.md" >>= embedFile),
    Topic "collections" "Manage roles and group publications into collections" $(makeRelativeToProject "help/collections.md" >>= embedFile),
    Topic "share" "Share member links and manage guest links" $(makeRelativeToProject "help/share.md" >>= embedFile),
    Topic "members" "Enroll people in a deployment and check their access" $(makeRelativeToProject "help/members.md" >>= embedFile),
    Topic "projects" "Associate publications with Mori projects" $(makeRelativeToProject "help/projects.md" >>= embedFile),
    Topic "agent" "Preview context or launch an interactive publishing assistant" $(makeRelativeToProject "help/agent.md" >>= embedFile)
  ]

topicSummaries :: [(Text, Text)]
topicSummaries = [(topic.name, topic.summary) | topic <- topics]

data HelpCommand = HelpCommand !(Maybe Text) !(Maybe Int)

helpCommandParser :: Options.Parser HelpCommand
helpCommandParser =
  HelpCommand
    <$> (Options.flag' Nothing (Options.long "list" <> Options.help "List available topics") <|> Options.optional topic)
    <*> Options.optional width
  where
    topic = Options.strArgument (Options.metavar "TOPIC" <> Options.help ("Available topics: " <> Text.unpack topicNames))
    width =
      Options.option
        (Options.eitherReader positiveWidth)
        (Options.long "width" <> Options.metavar "COLUMNS" <> Options.help "Wrap topic prose to this width")

    positiveWidth input = case readMaybe @Integer input of
      Just columns | columns > 0 && columns <= toInteger (maxBound @Int) -> Right (fromInteger columns)
      _ -> Left "Expected a positive width"

topicNames :: Text
topicNames = Text.intercalate ", " (map fst topicSummaries)

handleHelpCommand :: HelpCommand -> IO ()
handleHelpCommand (HelpCommand Nothing _) =
  TextIO.putStr $
    Text.unlines $
      ["HELP TOPICS", ""]
        <> ["  " <> name <> "  " <> summary | (name, summary) <- topicSummaries]
        <> ["", "Use hanmoto help TOPIC to read a guide."]
handleHelpCommand (HelpCommand (Just requested) requestedWidth) =
  case find (\topic -> topic.name == Text.toLower requested) topics of
    Nothing -> configExit 2 ("Unknown help topic. Available topics: " <> topicNames)
    Just topic -> do
      width <- resolveWidth requestedWidth
      Bytes.putStr (maybe topic.content (\columns -> encodeUtf8 (wrapProse columns (decodeUtf8 topic.content))) width)

resolveWidth :: Maybe Int -> IO (Maybe Int)
resolveWidth (Just width) = pure (Just width)
resolveWidth Nothing = do
  terminal <- hIsTerminalDevice stdout
  if terminal
    then do
      window <- Terminal.size
      pure $ do
        width <- Terminal.width <$> window
        if width > 0 then Just (min width 140) else Nothing
    else pure Nothing

wrapProse :: Int -> Text -> Text
wrapProse width = Text.intercalate "\n" . paragraphs . Text.splitOn "\n"
  where
    paragraphs [] = []
    paragraphs (line : rest)
      | verbatim line = line : paragraphs rest
      | otherwise =
          let (more, remaining) = span (not . verbatim) rest
           in wrapWords (concatMap Text.words (line : more)) <> paragraphs remaining

    verbatim line =
      Text.null line
        || Text.any isUpper line && line == Text.toUpper line
        || maybe False (isSpace . fst) (Text.uncons line)

    wrapWords [] = []
    wrapWords (word : wordsLeft) = fill word wordsLeft
    fill line [] = [line]
    fill line (word : wordsLeft)
      | Text.length line + 1 + Text.length word <= width = fill (line <> " " <> word) wordsLeft
      | otherwise = line : fill word wordsLeft
