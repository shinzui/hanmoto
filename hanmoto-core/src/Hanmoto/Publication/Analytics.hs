module Hanmoto.Publication.Analytics
  ( PolicyReaderToken,
    policyReaderToken,
    policyAuthorization,
    verifyPolicyAuthorization,
  )
where

import Control.Monad (guard)
import Data.ByteArray qualified as ByteArray
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)

newtype PolicyReaderToken = PolicyReaderToken ByteString

policyReaderToken :: Text -> Maybe PolicyReaderToken
policyReaderToken value = do
  let encoded = encodeUtf8 value
  decoded <- either (const Nothing) Just (Base64.decodeUnpadded encoded)
  guard (Bytes.length decoded == 32 && Base64.encodeUnpadded decoded == encoded)
  pure (PolicyReaderToken encoded)

policyAuthorization :: PolicyReaderToken -> ByteString
policyAuthorization (PolicyReaderToken token) = "Bearer " <> token

verifyPolicyAuthorization :: PolicyReaderToken -> ByteString -> Bool
verifyPolicyAuthorization = ByteArray.constEq . policyAuthorization
