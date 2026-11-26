module Main (main) where

import Data.Aeson (Value, encode, object, (.=))
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text.Encoding (decodeUtf8)
import Data.Time (UTCTime, addUTCTime)
import Data.Time.Clock.POSIX (posixSecondsToUTCTime)
import Hanmoto.Publication.Grant
import Hanmoto.Publication.Identity (newRevisionId)
import Hanmoto.Publication.KeySet
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertFailure, testCase, (@?=))

main :: IO ()
main =
  defaultMain $
    testGroup
      "Rotating key set"
      [ testCase "accepts the document a platform rotator published" publishedDocument,
        testCase "signs with the active key and verifies across a rotation" rotation,
        testCase "refuses a document without exactly one usable active key" refusals,
        testCase "rereads after the interval and keeps the last good value" reload
      ]

-- The public half of a key set that Nagare's rotator wrote on a local context.
published :: ByteString
published =
  "{\"history\":[{\"at\":\"2026-11-26T14:35:00.612664682Z\",\"kid\":\"k53\"}],\"keys\":[{\"alg\":\"EdDSA\",\"crv\":\"Ed25519\",\"kid\":\"k54\",\"kty\":\"OKP\",\"publishedAt\":\"2026-11-26T14:35:00.612664682Z\",\"status\":\"next\",\"use\":\"sig\",\"x\":\"92Z337jkUoglq4VlRBbKUADEvfs1Bv6fwwLgsF95l4c\"},{\"activatedAt\":\"2026-11-26T14:35:00.612664682Z\",\"alg\":\"EdDSA\",\"crv\":\"Ed25519\",\"kid\":\"k53\",\"kty\":\"OKP\",\"publishedAt\":\"2026-11-26T14:20:00.879796642Z\",\"status\":\"active\",\"use\":\"sig\",\"x\":\"Me_KDrX3A2mvUyMzjkWL6fZXybnUUu8fIRtA2_50nPE\"},{\"activatedAt\":\"2026-11-26T14:20:00.879796642Z\",\"alg\":\"EdDSA\",\"crv\":\"Ed25519\",\"kid\":\"k52\",\"kty\":\"OKP\",\"publishedAt\":\"2026-11-26T14:05:00.862023755Z\",\"status\":\"previous\",\"supersededAt\":\"2026-11-26T14:35:00.612664682Z\",\"use\":\"sig\",\"x\":\"vEjkdKhIqcTtKkc0ZU5Qq27Y5BzK8rR5UzYBDmt_y7w\"}],\"policy\":{\"overlapMinutes\":5,\"periodMinutes\":10},\"serial\":54}"

publishedDocument :: IO ()
publishedDocument = either (assertFailure . show) (const (pure ())) (parseVerifiers published)

rotation :: IO ()
rotation = do
  domain <- maybe (assertFailure "fixture domain") pure (contentDomain "content.fixture")
  publication <- KindID.genKindID @"pub"
  revision <- newRevisionId
  let before = document True [("k2", 2, "next"), ("k1", 1, "active")]
      after = document True [("k3", 3, "next"), ("k2", 2, "active"), ("k1", 1, "previous")]
      mint private = do
        signer <- requireRight (parseSigner private)
        fst <$> requireRight (mintGrant signer domain instant 600 publication revision (PrincipalGrant "user_fixture"))
      accepts public token = do
        verifiers <- requireRight (parseVerifiers public)
        either (assertFailure . show) (const (pure ())) (verifyGrant verifiers domain instant (publicationAuthority domain publication) token)
  old <- mint before
  new <- mint after
  -- A verifier one rotation behind or ahead of the signer still knows its key.
  accepts (document False [("k2", 2, "next"), ("k1", 1, "active")]) new
  accepts (document False [("k3", 3, "next"), ("k2", 2, "active"), ("k1", 1, "previous")]) old
  retired <- requireRight (parseVerifiers (document False [("k4", 4, "next"), ("k3", 3, "active"), ("k2", 2, "previous")]))
  either (@?= InvalidGrant) (const (assertFailure "a retired key verified")) $
    verifyGrant retired domain instant (publicationAuthority domain publication) old

refusals :: IO ()
refusals = do
  failure (parseSigner (document True [("k1", 1, "next")])) @?= Just NoActiveKey
  failure (parseSigner (document True [("k1", 1, "active"), ("k2", 2, "active")])) @?= Just SeveralActiveKeys
  failure (parseSigner (document False [("k1", 1, "active")])) @?= Just InvalidKeyMaterial
  failure (parseSigner "{}") @?= Just MalformedKeySet
  failure (parseVerifiers (document False [])) @?= Just InvalidKeyMaterial
  where
    failure = either Just (const Nothing)

reload :: IO ()
reload = do
  clock <- newIORef instant
  source <- newIORef (Right 1 :: Either () Int)
  current <- reloading (readIORef clock) 30 (readIORef source) >>= either (const (assertFailure "initial load")) pure
  writeIORef source (Right 2)
  current >>= (@?= 1)
  modifyIORef' clock (addUTCTime 30)
  current >>= (@?= 2)
  writeIORef source (Left ())
  modifyIORef' clock (addUTCTime 30)
  current >>= (@?= 2)
  writeIORef source (Right 3)
  current >>= (@?= 2)
  modifyIORef' clock (addUTCTime 30)
  current >>= (@?= 3)
  failed <- reloading (readIORef clock) 30 (pure (Left () :: Either () Int))
  either (const (pure ())) (const (assertFailure "a failed first load was accepted")) failed

instant :: UTCTime
instant = posixSecondsToUTCTime 1_800_000_000

document :: Bool -> [(Text, Int, Text)] -> ByteString
document private keys = Lazy.toStrict (encode (object ["keys" .= map key keys, "serial" .= length keys]))
  where
    key :: (Text, Int, Text) -> Value
    key (identifier, fill, status) =
      let seed = Bytes.replicate 32 (fromIntegral fill)
          public = either (error . show) (snd . verificationKey) (newSigner identifier seed)
       in object $
            ["kty" .= ("OKP" :: Text), "crv" .= ("Ed25519" :: Text), "kid" .= identifier, "status" .= status, "x" .= base64 public]
              <> ["d" .= base64 seed | private]
    base64 = decodeUtf8 . Base64.encodeUnpadded

requireRight :: (Show e) => Either e a -> IO a
requireRight = either (assertFailure . show) pure
