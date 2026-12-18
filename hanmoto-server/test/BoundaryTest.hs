module Main (main) where

import Data.Aeson (eitherDecode)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Server.App (mkApp)
import Hanmoto.Server.Cors (managementCors)
import Network.HTTP.Types
import Network.Wai (Middleware, requestHeaders, requestMethod)
import Network.Wai.Test (SRequest (..), SResponse (..), defaultRequest, runSession, setPath, srequest)
import Servant.Health (ProbeVerdict (Healthy))
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertFailure, testCase, (@?=))

main :: IO ()
main =
  defaultMain $
    testGroup
      "management HTTP boundary"
      [ testCase "unknown route returns a problem" $
          call id methodGet "/v1/nope" [] "" >>= expectProblem Problems.notFound,
        testCase "missing bearer token advertises the bearer challenge" $ do
          reply <- call id methodGet publications [] ""
          expectProblem Problems.invalidCredentials reply
          lookup "WWW-Authenticate" reply.simpleHeaders @?= Just "Bearer",
        testCase "malformed request body returns a problem" $
          call id methodPut "/v1/publications/pub_x" jsonRequest "{" >>= expectProblem Problems.bodyParseError,
        testCase "invalid query parameter returns a problem" $
          call id methodGet "/v1/publications/pub_x/discussion-source?canonicalRef=fixture&revisionNumber=bad" [] "" >>= expectProblem Problems.badRequest,
        testCase "wrong method lists supported methods" $ do
          reply <- call id methodPatch publications [] ""
          expectProblem Problems.methodNotAllowed reply
          lookup "Allow" reply.simpleHeaders @?= Just "GET, HEAD",
        testCase "unacceptable response media returns a problem" $
          call id methodGet publications [(hAccept, "text/plain")] "" >>= expectProblem Problems.notAcceptable,
        testCase "unsupported request media returns a problem" $
          call id methodPut "/v1/publications/pub_x" [(hContentType, "text/plain")] "{}"
            >>= expectProblem Problems.unsupportedMediaType,
        testCase "allowed preflight completes before authentication" $ do
          reply <- call cors methodOptions publications (preflight ui) ""
          reply.simpleStatus @?= status204
          lookup "Access-Control-Allow-Origin" reply.simpleHeaders @?= Just ui
          lookup "Access-Control-Allow-Headers" reply.simpleHeaders @?= Just "Authorization, Content-Type, Idempotency-Key, X-En-Biscuit, If-None-Match"
          lookup "Vary" reply.simpleHeaders @?= Just "Origin"
          lookup "Access-Control-Allow-Credentials" reply.simpleHeaders @?= Nothing,
        testCase "denied preflight returns a problem" $ do
          reply <- call cors methodOptions publications (preflight "https://elsewhere.test") ""
          expectProblem Problems.corsOriginDenied reply
          lookup "Access-Control-Allow-Origin" reply.simpleHeaders @?= Nothing,
        testCase "allowed origin can read an authentication error" $ do
          reply <- call cors methodGet publications [("Origin", ui)] ""
          expectProblem Problems.invalidCredentials reply
          lookup "Access-Control-Allow-Origin" reply.simpleHeaders @?= Just ui,
        testCase "CORS defaults to disabled" $
          call (managementCors []) methodOptions publications (preflight ui) "" >>= expectProblem Problems.methodNotAllowed
      ]
  where
    ui = "https://ui.hanmoto.test"
    cors = managementCors ["https://ui.hanmoto.test"]
    publications = "/v1/publications"
    preflight origin = [("Origin", origin), ("Access-Control-Request-Method", "GET")]
    jsonRequest = [(hContentType, "application/json"), (hAuthorization, "Bearer fixture")]

call :: Middleware -> Method -> ByteString -> RequestHeaders -> Lazy.ByteString -> IO SResponse
call middleware method path headers body = do
  app <- mkApp (pure Healthy) (pure Healthy)
  let request = (setPath defaultRequest path) {requestHeaders = headers, requestMethod = method}
  runSession (srequest (SRequest request body)) (middleware app)

expectProblem :: Problems.ProblemSpec -> SResponse -> IO ()
expectProblem spec reply = do
  statusCode reply.simpleStatus @?= spec.status
  (fst . Bytes.break (== 59) <$> lookup hContentType reply.simpleHeaders) @?= Just "application/problem+json"
  case eitherDecode @Problems.Problem reply.simpleBody of
    Left failure -> assertFailure failure
    Right value -> (value.code, value.status, value.retryable) @?= (spec.code, spec.status, spec.retryable)
