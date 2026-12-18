{-# LANGUAGE ImportQualifiedPost #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Hanmoto's private publication bucket.
--
-- Staged uploads under @staging/@ expire after one day. The API service
-- @hanmoto@ reads and writes and may sign upload URLs as itself. The content
-- gateway @hanmoto-gateway@ only reads. Each gets its own credential.
--
-- Review it with:
--   nagarectl bucket plan --file nagare/Buckets.hs --save-plan DIR
module Main (main) where

import Data.Text (Text)
import Data.Text qualified as Text
import Nagare.Dsl.Config (emitObjectBuckets)
import Nagare.Dsl.ObjectBucket
  ( BucketAccess (..),
    BucketGrant (..),
    ExpireRule (..),
    ObjectBucket (..),
    mkBucketName,
    mkObjectPrefix,
    mkPositiveDays,
    validateObjectBucket,
  )
import Nagare.Dsl.Types (mkNamespace, mkServiceName)
import System.Environment (lookupEnv)

publications :: Text -> Bool -> Either Text ObjectBucket
publications namespaceName thumbnails = do
  bucket <- mkBucketName "hanmoto-publications"
  ns <- mkNamespace namespaceName
  api <- mkServiceName "hanmoto"
  gateway <- mkServiceName "hanmoto-gateway"
  renderer <- mkServiceName "hanmoto-renderer"
  staging <- mkObjectPrefix "staging/"
  oneDay <- mkPositiveDays 1
  validateObjectBucket
    ObjectBucket
      { name = bucket,
        logicalKey = Nothing,
        expire = [ExpireRule {prefix = staging, afterDays = oneDay}],
        grants =
          [ BucketGrant {namespace = ns, workload = api, access = ReadWrite, signUrls = True},
            BucketGrant {namespace = ns, workload = gateway, access = ReadOnly, signUrls = False}
          ]
            <> [BucketGrant {namespace = ns, workload = renderer, access = ReadOnly, signUrls = False} | thumbnails]
      }

main :: IO ()
main = do
  namespaceName <- maybe "personal" Text.pack <$> lookupEnv "HANMOTO_NAGARE_NAMESPACE"
  thumbnails <- maybe False (not . null) <$> lookupEnv "HANMOTO_NAGARE_RENDERER_SECRET"
  either (ioError . userError . Text.unpack) (emitObjectBuckets . pure) (publications namespaceName thumbnails)
