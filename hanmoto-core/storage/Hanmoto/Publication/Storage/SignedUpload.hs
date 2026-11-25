module Hanmoto.Publication.Storage.SignedUpload
  ( BlobSigner,
    SigningFailure (..),
    SignedUpload (..),
    signStagedPut,
    iamSignBlob,
  )
where

import Control.Exception (catch)
import Control.Lens ((^.))
import Data.Aeson ((.:), (.=))
import Data.Aeson qualified as Json
import Data.Aeson.Types (parseMaybe)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64 qualified as Base64
import Data.ByteString.Char8 qualified as Ascii
import Data.ByteString.Lazy qualified as Lazy
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Encoding
import Data.Time (UTCTime, defaultTimeLocale, formatTime)
import Data.Word (Word64, Word8)
import Hanmoto.Publication.Manifest (Sha256, digestText, hashBytes)
import Hanmoto.Publication.Storage (UploadId, objectKeyText, stagingKey)
import Hanmoto.Publication.Storage.Gcs (GcsEnvironment)
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Types.Header (hAuthorization, hContentType)
import Network.HTTP.Types.Status (statusCode)
import Unkai (AccessToken (..), envLogger, envManager, envStore)
import Unkai.Auth qualified as Auth

type BlobSigner = ByteString -> IO (Either SigningFailure ByteString)

data SigningFailure = InvalidSigningParameters | SigningUnavailable
  deriving stock (Eq, Show)

-- A presigned upload is a bearer secret. Callers should keep it out of logs.
data SignedUpload = SignedUpload
  { url :: !Text,
    headers :: ![(Text, Text)]
  }

signStagedPut ::
  BlobSigner ->
  Text ->
  Text ->
  UTCTime ->
  Int ->
  UploadId ->
  Sha256 ->
  Word64 ->
  IO (Either SigningFailure SignedUpload)
signStagedPut sign serviceAccount bucket now expires upload digest size
  | expires < 1 || expires > 900 || Text.null serviceAccount || Text.null bucket =
      pure (Left InvalidSigningParameters)
  | otherwise = do
      signed <- sign toSign
      pure $ do
        signature <- signed
        if Bytes.null signature
          then Left SigningUnavailable
          else Right (SignedUpload (Encoding.decodeUtf8 (signedUrl signature)) requiredHeaders)
  where
    algorithm = "GOOG4-RSA-SHA256"
    host = "storage.googleapis.com"
    requestTime = Ascii.pack (formatTime defaultTimeLocale "%Y%m%dT%H%M%SZ" now)
    day = Ascii.pack (formatTime defaultTimeLocale "%Y%m%d" now)
    scope = day <> "/auto/storage/goog4_request"
    key = objectKeyText (stagingKey upload digest)
    path = "/" <> escape (Encoding.encodeUtf8 bucket) <> "/" <> Bytes.intercalate "/" (map (escape . Encoding.encodeUtf8) (Text.splitOn "/" key))
    signedHeaders = "content-length;host;x-goog-if-generation-match"
    contentLength = Ascii.pack (show size)
    canonicalHeaders =
      Bytes.intercalate
        "\n"
        ["content-length:" <> contentLength, "host:" <> host, "x-goog-if-generation-match:0", ""]
    requiredHeaders = [("Content-Length", Encoding.decodeUtf8 contentLength), ("x-goog-if-generation-match", "0")]
    query =
      Bytes.intercalate "&" $
        map
          (\(name, value) -> name <> "=" <> escape value)
          [ ("X-Goog-Algorithm", algorithm),
            ("X-Goog-Credential", Encoding.encodeUtf8 serviceAccount <> "/" <> scope),
            ("X-Goog-Date", requestTime),
            ("X-Goog-Expires", Ascii.pack (show expires)),
            ("X-Goog-SignedHeaders", signedHeaders)
          ]
    canonical = Bytes.intercalate "\n" ["PUT", path, query, canonicalHeaders, signedHeaders, "UNSIGNED-PAYLOAD"]
    toSign =
      Bytes.intercalate
        "\n"
        [algorithm, requestTime, scope, Encoding.encodeUtf8 (digestText (hashBytes (Lazy.fromStrict canonical)))]
    signedUrl signature = "https://" <> host <> path <> "?" <> query <> "&X-Goog-Signature=" <> hex signature

-- | Use the ADC token from the same SDK environment as the storage writer.
-- IAM Credentials signs remotely without exposing a service account private key.
iamSignBlob :: GcsEnvironment -> Text -> BlobSigner
iamSignBlob environment serviceAccount payload =
  let action = do
        let manager = environment ^. envManager
        credentials <- Auth.retrieveTokenFromStore (environment ^. envStore) (environment ^. envLogger) manager
        let Auth.OAuthToken (AccessToken accessToken) _ _ = credentials
            endpoint =
              "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/"
                <> Ascii.unpack (escape (Encoding.encodeUtf8 serviceAccount))
                <> ":signBlob"
        template <- HTTP.parseRequest endpoint
        response <-
          HTTP.httpLbs
            template
              { HTTP.method = "POST",
                HTTP.requestHeaders =
                  [ (hAuthorization, "Bearer " <> Encoding.encodeUtf8 accessToken),
                    (hContentType, "application/json")
                  ],
                HTTP.requestBody =
                  HTTP.RequestBodyLBS (Json.encode (Json.object ["payload" .= Encoding.decodeUtf8 (Base64.encode payload)])),
                HTTP.responseTimeout = HTTP.responseTimeoutMicro 10_000_000
              }
            manager
        let code = statusCode (HTTP.responseStatus response)
        pure $
          if code == 200
            then decodeSignature (HTTP.responseBody response)
            else Left SigningUnavailable
   in (action `catch` \(_ :: HTTP.HttpException) -> pure (Left SigningUnavailable))
        `catch` \(_ :: Auth.AuthError) -> pure (Left SigningUnavailable)

decodeSignature :: Lazy.ByteString -> Either SigningFailure ByteString
decodeSignature response =
  case Json.decode response >>= parseMaybe (Json.withObject "IAM signature" (.: "signedBlob")) of
    Nothing -> Left SigningUnavailable
    Just signed -> either (const (Left SigningUnavailable)) Right (Base64.decode (Encoding.encodeUtf8 signed))

escape :: ByteString -> ByteString
escape = Bytes.concatMap encode
  where
    encode byte
      | byte >= 65 && byte <= 90
          || byte >= 97 && byte <= 122
          || byte >= 48 && byte <= 57
          || byte `elem` [45, 46, 95, 126] =
          Bytes.singleton byte
      | otherwise = Bytes.cons 37 (encodeHex "0123456789ABCDEF" byte)

hex :: ByteString -> ByteString
hex = Bytes.concatMap (encodeHex "0123456789abcdef")

encodeHex :: ByteString -> Word8 -> ByteString
encodeHex alphabet byte =
  Bytes.pack [Bytes.index alphabet (fromIntegral byte `div` 16), Bytes.index alphabet (fromIntegral byte `mod` 16)]
