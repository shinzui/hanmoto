module Hanmoto.Renderer.Content (AssetResponse (..), renderOrigin, entryUrl, resolveAsset, assetResponse, readAsset) where

import Control.Monad (guard)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Char8 qualified as Char8
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8', encodeUtf8)
import Hanmoto.Gateway.Content
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Storage
import Network.HTTP.Types (ResponseHeaders, urlDecode, urlEncode)

data AssetResponse = AssetResponse !Int !ResponseHeaders !ByteString

renderOrigin :: Text
renderOrigin = "https://render.invalid"

prefix :: ByteString
prefix = "/~g/render/"

entryUrl :: Manifest -> ByteString
entryUrl manifest =
  encodeUtf8 renderOrigin
    <> prefix
    <> Bytes.intercalate "/" (map (urlEncode False . encodeUtf8) (Text.splitOn "/" (pathText (entryPath manifest))))

resolveAsset :: Manifest -> ByteString -> Maybe ManifestFile
resolveAsset manifest raw = do
  path <- Bytes.stripPrefix prefix raw
  guard (validEscapes path)
  segments <- traverse (either (const Nothing) Just . decodeUtf8' . urlDecode False) (Char8.split '/' path)
  requestedFile manifest segments
  where
    validEscapes input = case Bytes.break (== 37) input of
      (_, suffix) | Bytes.null suffix -> True
      (_, suffix) ->
        Bytes.length suffix >= 3
          && hex (Bytes.index suffix 1)
          && hex (Bytes.index suffix 2)
          && validEscapes (Bytes.drop 3 suffix)
    hex b = (b >= 48 && b <= 57) || (b >= 65 && b <= 70) || (b >= 97 && b <= 102)

assetResponse :: Manifest -> ManifestFile -> ByteString -> AssetResponse
assetResponse manifest file body =
  AssetResponse
    200
    ( representationHeaders file (file.path == entryPath manifest)
        <> contentHeaders ["'none'"] (Just renderOrigin) "private, no-store" policy
    )
    body
  where
    policy = if embeddableAsset (mediaTypeText file.media) then "cross-origin" else "same-site"

readAsset :: ObjectReader -> ManifestFile -> IO (Either StorageFailure ByteString)
readAsset reader file =
  fmap (>>= id) $ readBlob reader file.sha256Digest $ \info pull ->
    if info.bytes /= sizeBytes file.size || info.bytes > defaultManifestLimits.maxFileBytes
      then pure (Left mismatch)
      else drain pull info.bytes []
  where
    mismatch = SizeMismatch file.path
    drain pull remaining chunks = do
      chunk <- pull
      let received = fromIntegral (Bytes.length chunk)
      if Bytes.null chunk
        then pure (if remaining == 0 then Right (Bytes.concat (reverse chunks)) else Left mismatch)
        else
          if received > remaining
            then pure (Left mismatch)
            else drain pull (remaining - received) (chunk : chunks)
