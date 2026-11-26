{-# LANGUAGE ImportQualifiedPost #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The Ed25519 key set that signs Hanmoto view grants.
--
-- The platform rotates it every day and keeps a replaced key published for
-- two hours. A view grant lives at most one hour, so every outstanding grant
-- outlives a rotation. The API signs with the active key and the content
-- gateway verifies with every published key.
--
-- Review it with:
--   nagarectl keyset plan --file nagare/KeySets.hs --save-plan DIR
module Main (main) where

import Data.Text (Text)
import Data.Text qualified as Text
import Nagare.Dsl.Config (emitKeySets)
import Nagare.Dsl.KeySet (KeySet (..), mkKeySetName, mkMinutes, mkRotationPolicy)
import Nagare.Dsl.Types (mkNamespace)
import System.Environment (lookupEnv)

viewGrants :: Text -> Either Text KeySet
viewGrants namespaceName = do
  name <- mkKeySetName "hanmoto-view-grants"
  ns <- mkNamespace namespaceName
  day <- mkMinutes (24 * 60)
  twoHours <- mkMinutes 120
  rotation <- mkRotationPolicy day twoHours
  pure KeySet {name = name, logicalKey = Nothing, namespace = ns, rotation = rotation}

main :: IO ()
main = do
  namespaceName <- maybe "personal" Text.pack <$> lookupEnv "HANMOTO_NAGARE_NAMESPACE"
  either (ioError . userError . Text.unpack) (emitKeySets . pure) (viewGrants namespaceName)
