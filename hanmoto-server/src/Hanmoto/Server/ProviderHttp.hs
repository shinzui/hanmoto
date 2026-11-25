module Hanmoto.Server.ProviderHttp (postProvider) where

import Control.Exception (try)
import Data.Aeson (Value, eitherDecode)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Hanmoto.Server.Authority (AuthorityFailure (AuthorityUnavailable))
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (hAccept, hContentType, status200)

postProvider :: Http.Manager -> Http.Request -> ByteString -> ByteString -> Http.RequestBody -> IO (Either AuthorityFailure Value)
postProvider manager endpoint route media payload = do
  response <- try @Http.HttpException $
    Http.withResponse request manager $ \reply ->
      if Http.responseStatus reply == status200
        then do
          let limit = 1_000_000
          body <- Http.brReadSome (Http.responseBody reply) limit
          pure $
            if Lazy.length body >= fromIntegral limit
              then Left AuthorityUnavailable
              else either (const (Left AuthorityUnavailable)) Right (eitherDecode body)
        else pure (Left AuthorityUnavailable)
  pure (either (const (Left AuthorityUnavailable)) id response)
  where
    request =
      endpoint
        { Http.method = "POST",
          Http.path = Bytes.dropWhileEnd (== 47) (Http.path endpoint) <> route,
          Http.queryString = "",
          Http.requestHeaders = [(hContentType, media), (hAccept, "application/json")] <> Http.requestHeaders endpoint,
          Http.requestBody = payload,
          Http.redirectCount = 0,
          Http.responseTimeout = Http.responseTimeoutMicro 5_000_000,
          Http.checkResponse = \_ _ -> pure ()
        }
