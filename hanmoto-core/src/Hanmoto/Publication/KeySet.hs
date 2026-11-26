-- | Read a platform-rotated Ed25519 key set.
--
-- The platform publishes the key set as two JWK Set files (RFC 8037 keys) and
-- replaces them in place when a key rotates. A signer uses the key whose
-- @status@ is @active@. A verifier accepts every published key, which covers a
-- signer whose file is one rotation ahead or behind.
module Hanmoto.Publication.KeySet
  ( KeySetFailure (..),
    parseSigner,
    parseVerifiers,
    signerFile,
    verifiersFile,
    reloading,
  )
where

import Control.Exception (IOException, try)
import Control.Monad ((>=>))
import Data.Aeson (FromJSON (..), eitherDecodeStrict', withObject, (.:), (.:?))
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.IORef (atomicWriteIORef, newIORef, readIORef)
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Data.Time (NominalDiffTime, UTCTime, addUTCTime)
import Hanmoto.Publication.Grant (GrantSigner, GrantVerifiers, newSigner, newVerifiers)
import System.FilePath ((</>))

data KeySetFailure
  = UnreadableKeySet
  | MalformedKeySet
  | NoActiveKey
  | SeveralActiveKeys
  | InvalidKeyMaterial
  deriving stock (Eq, Show)

data Jwk = Jwk
  { keyType :: !Text,
    curve :: !Text,
    identifier :: !Text,
    public :: !Text,
    private :: !(Maybe Text),
    status :: !(Maybe Text)
  }

instance FromJSON Jwk where
  parseJSON = withObject "JWK" $ \fields ->
    Jwk
      <$> fields .: "kty"
      <*> fields .: "crv"
      <*> fields .: "kid"
      <*> fields .: "x"
      <*> fields .:? "d"
      <*> fields .:? "status"

newtype JwkSet = JwkSet [Jwk]

instance FromJSON JwkSet where
  parseJSON = withObject "JWK Set" (fmap JwkSet . (.: "keys"))

-- | The active signing key of a private key set document.
parseSigner :: ByteString -> Either KeySetFailure GrantSigner
parseSigner document = do
  keys <- parseKeys document
  case [key | key <- keys, key.status == Just "active"] of
    [] -> Left NoActiveKey
    [key] -> do
      seed <- maybe (Left InvalidKeyMaterial) decodeKey key.private
      first (const InvalidKeyMaterial) (newSigner key.identifier seed)
    _ -> Left SeveralActiveKeys

-- | Every published verification key of a public key set document.
parseVerifiers :: ByteString -> Either KeySetFailure GrantVerifiers
parseVerifiers document = do
  keys <- parseKeys document
  material <- traverse (\key -> (key.identifier,) <$> decodeKey key.public) keys
  first (const InvalidKeyMaterial) (newVerifiers material)

parseKeys :: ByteString -> Either KeySetFailure [Jwk]
parseKeys document = do
  JwkSet keys <- first (const MalformedKeySet) (eitherDecodeStrict' document)
  if all (\key -> key.keyType == "OKP" && key.curve == "Ed25519") keys
    then Right keys
    else Left MalformedKeySet

decodeKey :: Text -> Either KeySetFailure ByteString
decodeKey = first (const InvalidKeyMaterial) . Base64.decodeUnpadded . encodeUtf8

signerFile :: FilePath -> IO (Either KeySetFailure GrantSigner)
signerFile directory = readDocument (directory </> "private.json") parseSigner

verifiersFile :: FilePath -> IO (Either KeySetFailure GrantVerifiers)
verifiersFile directory = readDocument (directory </> "public.json") parseVerifiers

readDocument :: FilePath -> (ByteString -> Either KeySetFailure a) -> IO (Either KeySetFailure a)
readDocument path parse =
  either (\(_ :: IOException) -> Left UnreadableKeySet) parse <$> try (Bytes.readFile path)

-- | Load a value now and return an action that reads it again once it is older
-- than the interval. A failed reload keeps serving the last good value and is
-- retried after the interval, so a file caught mid-replacement costs nothing.
reloading :: IO UTCTime -> NominalDiffTime -> IO (Either e a) -> IO (Either e (IO a))
reloading clock interval load =
  load >>= traverse (start >=> (pure . current))
  where
    start value = do
      now <- clock
      newIORef (value, addUTCTime interval now)
    current cache = do
      (value, due) <- readIORef cache
      now <- clock
      if now < due
        then pure value
        else do
          loaded <- load
          let fresh = either (const value) id loaded
          atomicWriteIORef cache (fresh, addUTCTime interval now)
          pure fresh
