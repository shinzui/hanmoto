module Main (main) where

import Hanmoto.Server.App (mkApp)
import Servant.Health.TestKit (probeContractTests)
import Test.Tasty (defaultMain)

main :: IO ()
main = defaultMain (probeContractTests "hanmoto probes" mkApp)
