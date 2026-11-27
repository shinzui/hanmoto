module Hanmoto.Server.Problem
  ( problemServerError,
    problemResponse,
    problemFormatters,
    problemMiddleware,
    problemOnException,
  )
where

import Control.Exception (SomeException)
import Data.Aeson (encode)
import Data.ByteString qualified as Bytes
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Api.OpenApi (allowedMethods)
import Hanmoto.Api.Result qualified as Problems
import Network.HTTP.Types (ResponseHeaders, hContentLength, hContentType, mkStatus, statusCode)
import Network.Wai (Middleware, Response, mapResponseHeaders, pathInfo, responseHeaders, responseLBS, responseStatus)
import Servant.Server (ErrorFormatters (..), ServerError (..), defaultErrorFormatters)

problemMedia :: Bytes.ByteString
problemMedia = "application/problem+json"

problemServerError :: Problems.ProblemSpec -> Text -> ServerError
problemServerError spec detail =
  ServerError spec.status (Text.unpack spec.title) (encode (Problems.problem spec detail)) [(hContentType, problemMedia)]

problemResponse :: Problems.ProblemSpec -> Text -> ResponseHeaders -> Response
problemResponse spec detail headers =
  responseLBS
    (mkStatus spec.status (encodeUtf8 spec.title))
    ((hContentType, problemMedia) : filter (\(name, _) -> name /= hContentType && name /= hContentLength) headers)
    (encode (Problems.problem spec detail))

problemFormatters :: ErrorFormatters
problemFormatters =
  defaultErrorFormatters
    { bodyParserErrorFormatter = parseError Problems.bodyParseError,
      urlParseErrorFormatter = parseError Problems.badRequest,
      headerParseErrorFormatter = parseError Problems.badRequest,
      notFoundErrorFormatter = const (problemServerError Problems.notFound "The requested route does not exist")
    }
  where
    parseError spec _ _ message = problemServerError spec (Text.pack message)

problemMiddleware :: Middleware
problemMiddleware application request respond = case pathInfo request of
  "v1" : _ -> application request (respond . format)
  _ -> application request respond
  where
    format response =
      let headers = responseHeaders response
          problemResponseWith spec detail = problemResponse spec detail headers
       in case statusCode (responseStatus response) of
            401 -> mapResponseHeaders (addHeader "WWW-Authenticate" "Bearer") response
            405 ->
              let methods = encodeUtf8 (Text.intercalate ", " (allowedMethods (pathInfo request)))
               in problemResponse Problems.methodNotAllowed "The route does not support this method" (addHeader "Allow" methods headers)
            406 -> problemResponseWith Problems.notAcceptable "The requested response media type is unavailable"
            415 -> problemResponseWith Problems.unsupportedMediaType "The request body uses an unsupported media type"
            _ -> response
    addHeader name value headers
      | any ((== name) . fst) headers = headers
      | otherwise = (name, value) : headers

problemOnException :: SomeException -> Response
problemOnException _ = problemResponse Problems.internalError "The service could not complete the request" [("Cache-Control", "private, no-store")]
