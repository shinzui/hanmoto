{-# LANGUAGE CPP #-}
{-# LANGUAGE TemplateHaskell #-}

module Version (appVersionWithGit, renderVersion) where

import Control.Applicative ((<|>))
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Version (showVersion)
import GitHash (giHash, tGitInfoCwdTry)
import Paths_hanmoto_client (version)

appVersionWithGit :: Text
appVersionWithGit = renderVersion (Text.pack (showVersion version)) gitRevision packagedRevision
  where
    gitRevision = either (const Nothing) (Just . Text.pack . giHash) $$tGitInfoCwdTry

packagedRevision :: Maybe Text
#ifdef GIT_HASH
packagedRevision = Just GIT_HASH
#else
packagedRevision = Nothing
#endif

renderVersion :: Text -> Maybe Text -> Maybe Text -> Text
renderVersion number git packaged =
  "hanmoto v" <> number <> maybe "" (\revision -> " (" <> Text.take 7 revision <> ")") (git <|> packaged)
