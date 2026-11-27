module Main (main) where

import Data.Aeson.Encode.Pretty (Config (..), Indent (..), defConfig, encodePretty')
import Data.ByteString.Lazy.Char8 qualified as LBS
import Hanmoto.Api.OpenApi (openApi)

main :: IO ()
main = LBS.putStrLn (encodePretty' defConfig {confIndent = Spaces 2, confCompare = compare} openApi)
