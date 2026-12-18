module Hanmoto.Publication.Thumbnail
  ( thumbnailWidth,
    thumbnailHeight,
    maxThumbnailBytes,
    webpDimensions,
    validThumbnail,
    validLegacyThumbnail,
    RendererToken,
    rendererToken,
    rendererAuthorization,
    verifyRendererAuthorization,
  )
where

import Control.Monad (guard)
import Data.Bits (shiftL, shiftR, (.&.))
import Data.ByteArray qualified as ByteArray
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Data.Word (Word64)

thumbnailWidth, thumbnailHeight :: Int
thumbnailWidth = 1920
thumbnailHeight = 1200

maxThumbnailBytes :: Word64
maxThumbnailBytes = 262144

webpDimensions :: ByteString -> Maybe (Int, Int)
webpDimensions bytes = do
  guard (Bytes.length bytes >= 25 && tag 0 == "RIFF" && tag 8 == "WEBP")
  guard (number 4 4 + 8 == Bytes.length bytes)
  if tag 12 == "VP8X"
    then do
      (size, next) <- chunk 12
      guard (size == 10)
      let canvas = (number 24 3 + 1, number 27 3 + 1)
      frame <- imageChunk next
      guard (frame == canvas)
      pure canvas
    else imageDimensions 12
  where
    chunk offset = do
      guard (offset + 8 <= Bytes.length bytes)
      let size = number (offset + 4) 4
          next = offset + 8 + size + size `mod` 2
      guard (next <= Bytes.length bytes)
      pure (size, next)
    imageChunk offset = case tag offset of
      "VP8 " -> imageDimensions offset
      "VP8L" -> imageDimensions offset
      _ -> chunk offset >>= imageChunk . snd
    imageDimensions offset = do
      (size, _) <- chunk offset
      let start = offset + 8
      case tag offset of
        "VP8 "
          | size >= 10 && Bytes.take 3 (Bytes.drop (start + 3) bytes) == "\x9d\x01\x2a" ->
              Just (number (start + 6) 2 .&. 0x3fff, number (start + 8) 2 .&. 0x3fff)
        "VP8L"
          | size >= 5 && Bytes.index bytes start == 0x2f ->
              let dimensions = number (start + 1) 4
               in Just ((dimensions .&. 0x3fff) + 1, ((dimensions `shiftR` 14) .&. 0x3fff) + 1)
        _ -> Nothing
    tag offset = Bytes.take 4 (Bytes.drop offset bytes)
    number offset count = sum [fromIntegral (Bytes.index bytes (offset + i)) `shiftL` (8 * i) | i <- [0 .. count - 1]]

validThumbnail :: ByteString -> Bool
validThumbnail = validThumbnailAt (thumbnailWidth, thumbnailHeight)

validLegacyThumbnail :: ByteString -> Bool
validLegacyThumbnail = validThumbnailAt (640, 400)

validThumbnailAt :: (Int, Int) -> ByteString -> Bool
validThumbnailAt dimensions bytes =
  fromIntegral (Bytes.length bytes) <= maxThumbnailBytes
    && webpDimensions bytes == Just dimensions

newtype RendererToken = RendererToken ByteString

rendererToken :: Text -> Maybe RendererToken
rendererToken value = do
  let encoded = encodeUtf8 value
  decoded <- either (const Nothing) Just (Base64.decodeUnpadded encoded)
  guard (Bytes.length decoded == 32 && Base64.encodeUnpadded decoded == encoded)
  pure (RendererToken encoded)

rendererAuthorization :: RendererToken -> ByteString
rendererAuthorization (RendererToken token) = "Bearer " <> token

verifyRendererAuthorization :: RendererToken -> ByteString -> Bool
verifyRendererAuthorization = ByteArray.constEq . rendererAuthorization
