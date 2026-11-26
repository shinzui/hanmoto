{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Publication.Grant
  ( ContentDomain,
    contentDomain,
    publicationAuthority,
    publicationOrigin,
    GrantSubject (..),
    GrantClaims (..),
    GrantSigner,
    GrantVerifiers,
    GrantFailure (..),
    newSigner,
    verificationKey,
    newVerifiers,
    mintGrant,
    verifyGrant,
    grantUrl,
    grantExpiry,
  )
where

import Control.Monad (guard, unless)
import Crypto.Error (CryptoFailable (..))
import Crypto.PubKey.Ed25519 qualified as Ed25519
import Data.Aeson (FromJSON, ToJSON, eitherDecodeStrict', encode)
import Data.ByteArray qualified as ByteArray
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.ByteString.Lazy qualified as Lazy
import Data.Char (isAsciiLower, isDigit)
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Time (UTCTime)
import Data.Time.Clock.POSIX (posixSecondsToUTCTime, utcTimeToPOSIXSeconds)
import GHC.Generics (Generic)
import Hanmoto.Publication.Identity (PublicationId, RevisionId)
import Text.Read (readMaybe)

newtype ContentDomain = ContentDomain Text

-- | A DNS suffix with an optional non-default HTTPS port for local fixtures.
contentDomain :: Text -> Maybe ContentDomain
contentDomain value = do
  let (host, port) = Text.breakOn ":" value
      labels = Text.splitOn "." host
  guard (Text.length host <= 222 && length labels >= 2 && all dnsLabel labels)
  case Text.uncons port of
    Nothing -> pure (ContentDomain host)
    Just (_, number) -> do
      parsed <- readMaybe (Text.unpack number) :: Maybe Int
      guard (parsed > 0 && parsed <= 65535 && Text.pack (show parsed) == number)
      pure (ContentDomain (if parsed == 443 then host else value))
  where
    dnsLabel label =
      not (Text.null label)
        && Text.length label <= 63
        && not (Text.isPrefixOf "-" label || Text.isSuffixOf "-" label)
        && Text.all (\c -> isAsciiLower c || isDigit c || c == '-') label

publicationAuthority :: ContentDomain -> PublicationId -> Text
publicationAuthority (ContentDomain suffix) publication = "pub-" <> Text.drop 4 (KindID.toText publication) <> "." <> suffix

publicationOrigin :: ContentDomain -> PublicationId -> Text
publicationOrigin domain publication = "https://" <> publicationAuthority domain publication

data GrantSubject = PrincipalGrant !Text | ShareGrant !Text
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

data GrantClaims = GrantClaims
  { publication :: !PublicationId,
    revision :: !RevisionId,
    subject :: !GrantSubject,
    origin :: !Text,
    issuedAt :: !Int64,
    expiresAt :: !Int64,
    keyId :: !Text
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

data GrantSigner = GrantSigner !Text !Ed25519.SecretKey !Ed25519.PublicKey

newtype GrantVerifiers = GrantVerifiers (Map Text Ed25519.PublicKey)

data GrantFailure = InvalidGrant | ExpiredGrant | InvalidKey | InvalidLifetime
  deriving stock (Eq, Show)

newSigner :: Text -> ByteString -> Either GrantFailure GrantSigner
newSigner identifier key = do
  unless (validKeyId identifier) (Left InvalidKey)
  secret <- crypto InvalidKey (Ed25519.secretKey key)
  pure (GrantSigner identifier secret (Ed25519.toPublic secret))

verificationKey :: GrantSigner -> (Text, ByteString)
verificationKey (GrantSigner identifier _ public) = (identifier, ByteArray.convert public)

newVerifiers :: [(Text, ByteString)] -> Either GrantFailure GrantVerifiers
newVerifiers supplied = do
  -- A rotating key set publishes its next, active and previous keys.
  unless (not (null supplied) && length supplied <= 4) (Left InvalidKey)
  pairs <- traverse decode supplied
  let keys = Map.fromList pairs
  unless (length pairs == Map.size keys) (Left InvalidKey)
  pure (GrantVerifiers keys)
  where
    decode (identifier, key) = do
      unless (validKeyId identifier) (Left InvalidKey)
      (identifier,) <$> crypto InvalidKey (Ed25519.publicKey key)

validKeyId :: Text -> Bool
validKeyId identifier =
  not (Text.null identifier)
    && Text.length identifier <= 64
    && Text.all (\c -> isAsciiLower c || isDigit c || c == '-') identifier

mintGrant :: GrantSigner -> ContentDomain -> UTCTime -> Int -> PublicationId -> RevisionId -> GrantSubject -> Either GrantFailure (Text, GrantClaims)
mintGrant (GrantSigner identifier secret public) domain now lifetime publication revision subject = do
  unless (lifetime > 0 && lifetime <= 3_600) (Left InvalidLifetime)
  unless (validSubject subject) (Left InvalidGrant)
  let issued = floor (utcTimeToPOSIXSeconds now)
      claims = GrantClaims publication revision subject (publicationOrigin domain publication) issued (issued + fromIntegral lifetime) identifier
      payload = Base64.encodeUnpadded (Lazy.toStrict (encode claims))
      signed = Ed25519.sign secret public (signingInput payload)
  pure (decodeUtf8 ("v1." <> payload <> "." <> Base64.encodeUnpadded (ByteArray.convert signed)), claims)

verifyGrant :: GrantVerifiers -> ContentDomain -> UTCTime -> Text -> Text -> Either GrantFailure GrantClaims
verifyGrant (GrantVerifiers keys) domain now host token = do
  unless (Text.length token <= 4_096) (Left InvalidGrant)
  (payload, encodedSignature) <- case Bytes.split 46 (encodeUtf8 token) of
    ["v1", claims, signed] -> Right (claims, signed)
    _ -> Left InvalidGrant
  claims <- firstInvalid (Base64.decodeUnpadded payload >>= eitherDecodeStrict')
  key <- maybe (Left InvalidGrant) Right (Map.lookup claims.keyId keys)
  signature <- firstInvalid (Base64.decodeUnpadded encodedSignature) >>= crypto InvalidGrant . Ed25519.signature
  unless (Ed25519.verify key (signingInput payload) signature) (Left InvalidGrant)
  unless
    ( claims.origin == publicationOrigin domain claims.publication
        && Text.toLower host == publicationAuthority domain claims.publication
        && validSubject claims.subject
        && claims.issuedAt < claims.expiresAt
        && toInteger claims.expiresAt - toInteger claims.issuedAt <= 3_600
        && posixSecondsToUTCTime (fromIntegral claims.issuedAt) <= now
    )
    (Left InvalidGrant)
  unless (now < posixSecondsToUTCTime (fromIntegral claims.expiresAt)) (Left ExpiredGrant)
  pure claims
  where
    firstInvalid :: Either e a -> Either GrantFailure a
    firstInvalid = either (const (Left InvalidGrant)) Right

grantUrl :: Text -> GrantClaims -> Text
grantUrl token claims = claims.origin <> "/~g/" <> token <> "/"

grantExpiry :: GrantClaims -> UTCTime
grantExpiry claims = posixSecondsToUTCTime (fromIntegral claims.expiresAt)

validSubject :: GrantSubject -> Bool
validSubject subject = case subject of
  PrincipalGrant identifier -> valid identifier
  ShareGrant identifier -> valid identifier
  where
    valid identifier = not (Text.null identifier) && Text.length identifier <= 256

signingInput :: ByteString -> ByteString
signingInput payload = "hanmoto-view-grant.v1." <> payload

crypto :: GrantFailure -> CryptoFailable a -> Either GrantFailure a
crypto failure = \case
  CryptoPassed value -> Right value
  CryptoFailed _ -> Left failure
