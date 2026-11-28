module Hanmoto.Server.ProviderHttp (postProvider, postOAuth, queryProvider) where

import Control.Exception (try)
import Data.Aeson (Result (..), Value, eitherDecode, fromJSON)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Hanmoto.Server.Authority (AuthorityFailure (AuthorityUnavailable))
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (Status, hAccept, hContentType, status200, status400)
import Relay.Pagination.Servant (RelayPageError)

postProvider :: Http.Manager -> Http.Request -> ByteString -> ByteString -> Http.RequestBody -> IO (Either AuthorityFailure Value)
postProvider manager endpoint route media payload =
  fmap (fmap snd) (requestProvider manager endpoint route "" media payload [status200])

postOAuth :: Http.Manager -> Http.Request -> Http.RequestBody -> IO (Either AuthorityFailure (Status, Value))
postOAuth manager endpoint payload =
  requestProvider manager endpoint "/oauth/token" "" "application/x-www-form-urlencoded" payload [status200, status400]

queryProvider :: Http.Manager -> Http.Request -> ByteString -> ByteString -> Http.RequestBody -> IO (Either AuthorityFailure (Either RelayPageError Value))
queryProvider manager endpoint route query payload = do
  reply <- requestProvider manager endpoint route query "application/json" payload [status200, status400]
  pure $ do
    (status, body) <- reply
    if status == status200
      then Right (Right body)
      else case fromJSON body of
        Success paginationError -> Right (Left paginationError)
        Error _ -> Left AuthorityUnavailable

requestProvider :: Http.Manager -> Http.Request -> ByteString -> ByteString -> ByteString -> Http.RequestBody -> [Status] -> IO (Either AuthorityFailure (Status, Value))
requestProvider manager endpoint route query media payload expected = do
  response <- try @Http.HttpException $
    Http.withResponse request manager $ \reply ->
      if Http.responseStatus reply `elem` expected
        then do
          let limit = 1_000_000
          body <- Http.brReadSome (Http.responseBody reply) limit
          pure $
            if Lazy.length body >= fromIntegral limit
              then Left AuthorityUnavailable
              else either (const (Left AuthorityUnavailable)) (Right . (Http.responseStatus reply,)) (eitherDecode body)
        else pure (Left AuthorityUnavailable)
  pure (either (const (Left AuthorityUnavailable)) id response)
  where
    request =
      endpoint
        { Http.method = "POST",
          Http.path = Bytes.dropWhileEnd (== 47) (Http.path endpoint) <> route,
          Http.queryString = query,
          Http.requestHeaders = [(hContentType, media), (hAccept, "application/json")] <> Http.requestHeaders endpoint,
          Http.requestBody = payload,
          Http.redirectCount = 0,
          Http.responseTimeout = Http.responseTimeoutMicro 5_000_000,
          Http.checkResponse = \_ _ -> pure ()
        }
