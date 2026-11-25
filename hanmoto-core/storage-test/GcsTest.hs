module Main (main) where

import Data.Aeson ((.=))
import Data.Aeson qualified as Json
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64 qualified as Base64
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (atomicModifyIORef', newIORef, readIORef)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Encoding
import Data.Time (UTCTime)
import Hanmoto.Publication.Manifest (sha256)
import Hanmoto.Publication.Storage
import Hanmoto.Publication.Storage.Gcs
import Hanmoto.Publication.Storage.SignedUpload
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types
import Network.Wai
import Network.Wai.Handler.Warp (testWithApplication)
import System.IO (hClose)
import System.IO.Temp (withSystemTempFile)
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))
import Unkai qualified

main :: IO ()
main =
  defaultMain $
    testGroup
      "Unkai storage transport"
      [ testCase "conditions creation, media, rewrite, inventory and deletion on the wire" storageTest,
        testCase "sends the canonical signed PUT payload to IAM Credentials" signingTest
      ]

storageTest :: IO ()
storageTest = do
  upload <- requireRight (KindID.parseText @"upload" "upload_01h455vb4pex5vsknk084sn02q")
  digest <- maybe (assertFailure "fixture digest") pure (sha256 (Text.replicate 64 "a"))
  let staged = stagingKey upload digest
      live = blobKey digest
      objects = ["storage", "v1", "b", bucket, "o"]
      stagedPath = objects ++ [objectKeyText staged]
      livePath = objects ++ [objectKeyText live]
      rewritePath = stagedPath ++ ["rewriteTo", "b", bucket, "o", objectKeyText live]
      stagedInfo = ObjectInfo (Generation "19") 3
      liveInfo = ObjectInfo (Generation "23") 3
      stagedMetadata = metadata staged "19"
      liveMetadata = metadata live "23"
      insert = post ("upload" : objects) [("ifGenerationMatch", "0"), ("uploadType", "multipart")] (contains "abc")
      inspect = get stagedPath [] (json status200 stagedMetadata)
      rewrite query = post rewritePath ([("ifGenerationMatch", "0"), ("ifSourceGenerationMatch", "19")] ++ query) (pure . const ())
      list query = get objects ([("prefix", "blobs/sha256/")] ++ query)
      missing = json status404 (serviceError 404 "notFound")
      stale = json status412 (serviceError 412 "conditionNotMet")
  withFixture
    [ insert (json status200 stagedMetadata),
      insert stale,
      inspect,
      get stagedPath [("ifGenerationMatch", "19"), ("alt", "media")] (responseLBS status200 [(hContentType, "application/octet-stream")] "abc"),
      inspect,
      rewrite [] (json status200 (Json.object ["done" .= False, "rewriteToken" .= ("more" :: Text)])),
      rewrite [("rewriteToken", "more")] (json status200 (Json.object ["done" .= True, "resource" .= liveMetadata])),
      list [] (json status200 (Json.object ["items" .= [liveMetadata], "nextPageToken" .= ("next" :: Text)])),
      list [("pageToken", "next")] (json status200 (Json.object ["items" .= ([] :: [Json.Value])])),
      route methodDelete stagedPath [("ifGenerationMatch", "19")] (pure . const ()) (responseLBS status204 [] ""),
      route methodDelete livePath [("ifGenerationMatch", "19")] (pure . const ()) stale,
      get stagedPath [] missing
    ]
    $ \environment -> do
      let reader = gcsReader environment bucket
          writer = gcsWriter environment bucket
          create bytes limit = bodyReader bytes >>= writer.createObject staged limit
          readBytes expected = withObject reader staged expected (\info body -> (info,) <$> drain body)
      create "abcd" 3 >>= (@?= Left (ObjectTooLarge staged 3))
      create "abc" 3 >>= (@?= Right stagedInfo)
      create "abc" 3 >>= (@?= Left (AlreadyExists staged))
      readBytes (Just stagedInfo.generation) >>= (@?= Right (stagedInfo, "abc"))
      readBytes (Just (Generation "18")) >>= (@?= Left (GenerationChanged staged))
      writer.copyObjectIfAbsent staged stagedInfo.generation live >>= (@?= Right liveInfo)
      writer.listBlobs >>= (@?= Right [(digest, liveInfo)])
      writer.deleteObject staged stagedInfo.generation >>= (@?= Right True)
      writer.deleteObject live stagedInfo.generation >>= (@?= Left (GenerationChanged live))
      reader.inspectObject staged >>= (@?= Left (MissingObject staged))

signingTest :: IO ()
signingTest = do
  upload <- requireRight (KindID.parseText @"upload" "upload_01h455vb4pex5vsknk084sn02q")
  digest <- maybe (assertFailure "fixture digest") pure (sha256 (Text.replicate 64 "a"))
  let account = "publisher@fixture.iam.gserviceaccount.com"
      instant = read "2026-11-25 00:00:00 UTC" :: UTCTime
      canonical = "GOOG4-RSA-SHA256\n20261125T000000Z\n20261125/auto/storage/goog4_request\nb770bded5f5032aaac55c6dc3059ed05fa4fb75995bde4722c1756238f32335c"
      endpoint = ["v1", "projects", "-", "serviceAccounts", account <> ":signBlob"]
      expectedBody = Json.encode (Json.object ["payload" .= Encoding.decodeUtf8 (Base64.encode canonical)])
  withFixture
    [post endpoint [] (@?= expectedBody) (json status200 (Json.object ["signedBlob" .= ("q80=" :: Text)]))]
    $ \environment -> do
      let sign = iamSignBlob environment account
      signed <- signStagedPut sign account bucket instant 120 upload digest 3 >>= requireRight
      signed.headers @?= [("Content-Length", "3"), ("x-goog-if-generation-match", "0")]
      assertBool "staging-only URL" $ ("https://storage.googleapis.com/" <> bucket <> "/" <> objectKeyText (stagingKey upload digest) <> "?") `Text.isPrefixOf` signed.url
      assertBool "short expiry" $ "&X-Goog-Expires=120&" `Text.isInfixOf` signed.url
      assertBool "IAM signature hex" $ "&X-Goog-Signature=abcd" `Text.isSuffixOf` signed.url
      invalid <- signStagedPut sign account bucket instant 901 upload digest 3
      either (\failure -> failure @?= InvalidSigningParameters) (const (assertFailure "excessive expiry accepted")) invalid

bucket :: Text
bucket = "test-bucket"

metadata :: ObjectKey -> Text -> Json.Value
metadata key generation = Json.object ["name" .= objectKeyText key, "generation" .= generation, "size" .= ("3" :: Text)]

serviceError :: Int -> Text -> Json.Value
serviceError code reason =
  Json.object ["error" .= Json.object ["code" .= code, "message" .= reason, "errors" .= [Json.object ["reason" .= reason, "message" .= reason]]]]

json :: Status -> Json.Value -> Response
json status = responseLBS status [(hContentType, "application/json")] . Json.encode

type ExpectedRequest = Request -> IO Response

route :: Method -> [Text] -> [(ByteString, ByteString)] -> (Lazy.ByteString -> IO ()) -> Response -> ExpectedRequest
route method path query checkBody response request = do
  requestMethod request @?= method
  pathInfo request @?= path
  lookup hAuthorization (requestHeaders request) @?= Just "Bearer fixture-token"
  mapM_ (\(key, value) -> lookup key (queryString request) @?= Just (Just value)) query
  strictRequestBody request >>= checkBody
  pure response

get :: [Text] -> [(ByteString, ByteString)] -> Response -> ExpectedRequest
get path query = route methodGet path query (@?= "")

post :: [Text] -> [(ByteString, ByteString)] -> (Lazy.ByteString -> IO ()) -> Response -> ExpectedRequest
post = route methodPost

contains :: ByteString -> Lazy.ByteString -> IO ()
contains expected = assertBool "request contains uploaded bytes" . Bytes.isInfixOf expected . Lazy.toStrict

withFixture :: [ExpectedRequest] -> (GcsEnvironment -> IO ()) -> IO ()
withFixture expected action = do
  remaining <- newIORef expected
  let application request respond = do
        next <- atomicModifyIORef' remaining $ \case
          [] -> ([], Nothing)
          (first : rest) -> (rest, Just first)
        response <- maybe (assertFailure "unexpected SDK request") (\check -> check request) next
        respond response
  testWithApplication (pure application) $ \port ->
    withSystemTempFile "hanmoto-unkai-fixture-token" $ \path handle -> do
      Bytes.hPut handle "fixture-token"
      hClose handle
      manager <-
        Http.newManager $
          Http.defaultManagerSettings
            { Http.managerModifyRequest = \request ->
                pure request {Http.host = "127.0.0.1", Http.port = port, Http.secure = False}
            }
      environment <- Unkai.newEnvWith (Unkai.FromTokenFile path) (\_ _ -> pure ()) manager
      action environment
      readIORef remaining >>= \unchecked -> length unchecked @?= 0

bodyReader :: ByteString -> IO BodyReader
bodyReader bytes = do
  state <- newIORef bytes
  pure (atomicModifyIORef' state ("",))

drain :: BodyReader -> IO ByteString
drain source = do
  next <- source
  if Bytes.null next then pure "" else (next <>) <$> drain source

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure
