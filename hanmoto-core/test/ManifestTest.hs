module Main (main) where

import Data.ByteString.Lazy qualified as Bytes
import Data.Either (isLeft)
import Data.KindID qualified as KindID
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Hanmoto.Publication.Identity
import Hanmoto.Publication.Manifest
import System.FilePath ((</>))
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

main :: IO ()
main =
  defaultMain $
    testGroup
      "publication manifest"
      [ testCase "canonical bytes, bundle payloads and digest agree" $ do
          bytes <- Bytes.readFile (fixture </> "canonical.json")
          expected <- Text.strip <$> TextIO.readFile (fixture </> "canonical.sha256")
          manifest <- requireRight (decodeCanonicalManifest bytes)
          encodeManifest manifest @?= bytes
          digestText (manifestDigest manifest) @?= expected
          pathText (entryPath manifest) @?= "index.html"
          mapM_ verifyFile (manifestFiles manifest),
        testCase "default entry, file ordering and equivalent Unicode produce identical bytes" $ do
          bytes <- Bytes.readFile (fixture </> "canonical.json")
          manifest <- requireRight (decodeCanonicalManifest bytes)
          decomposed <- requireJust (relativePath "assets/cafe\x0301.css")
          let replaceUnicode file
                | pathText file.path == "assets/café.css" = file {path = decomposed}
                | otherwise = file
          reordered <- requireRight (makeManifest defaultManifestLimits Nothing (map replaceUnicode (reverse (manifestFiles manifest))))
          encodeManifest reordered @?= bytes
          upper <- requireJust (relativePath "assets/A.css")
          lower <- requireJust (relativePath "assets/a.css")
          upperFile <- requireJust (lookup upper [(file.path, file) | file <- manifestFiles reordered])
          caseDistinct <- requireRight (makeManifest defaultManifestLimits Nothing (upperFile {path = lower} : manifestFiles reordered))
          assertBool "paths differing only by case are distinct" $
            all (`elem` map (.path) (manifestFiles caseDistinct)) [upper, lower],
        testCase "canonical decoding rejects alternate wire encodings" $ do
          canonical <- Bytes.readFile (fixture </> "canonical.json")
          let pretty = canonical <> "\n"
          assertBool "stored bytes are checked" (isLeft (decodeCanonicalManifest pretty))
          assertBool "ingress accepts JSON whitespace" (not (isLeft (decodeManifest defaultManifestLimits pretty))),
        testCase "traversal, malformed paths and declared metadata are rejected" $ do
          mapM_ (\path -> relativePath path @?= Nothing) ["", "/index.html", "a//b", "./index.html", "a/../b", "a\\b", "a\NULb"]
          sha256 (Text.replicate 64 "G") @?= Nothing
          byteSize (-1) @?= Nothing
          mediaType "text/html\r\nx: bad" @?= Nothing
          mediaType "TEXT/HTML" @?= mediaType "text/html"
          mediaType "text/*" @?= Nothing,
        testCase "duplicates, entry requirements and all limits are enforced" $ do
          manifest <- Bytes.readFile (fixture </> "canonical.json") >>= requireRight . decodeCanonicalManifest
          let files = manifestFiles manifest
          accent <- requireJust (relativePath "assets/café.css")
          accentFile <- requireJust (lookup accent [(file.path, file) | file <- files])
          decomposed <- requireJust (relativePath "assets/cafe\x0301.css")
          makeManifest defaultManifestLimits Nothing (accentFile {path = decomposed} : files)
            @?= Left (DuplicatePath accent)
          makeManifest defaultManifestLimits (Just accent) files @?= Left (EntryIsNotHtml accent)
          makeManifest defaultManifestLimits Nothing [] @?= Left (MissingEntry (entryPath manifest))
          checkLimits (ManifestLimits 1 1000 1000) manifest @?= Left (TooManyFiles 1)
          mapM_ (\limit -> assertBool "file and total limits are enforced" (isLeft (checkLimits limit manifest))) $
            [ManifestLimits 100 1 1000, ManifestLimits 100 1000 1],
        testCase "publication, revision and share identifiers retain distinct TypeID prefixes" $ do
          publication <- KindID.genKindID @"pub"
          revision <- KindID.genKindID @"rev"
          share <- KindID.genKindID @"share"
          KindID.parseText (KindID.toText publication) @?= Right (publication :: PublicationId)
          KindID.parseText (KindID.toText revision) @?= Right (revision :: RevisionId)
          KindID.parseText (KindID.toText share) @?= Right (share :: ShareId)
          assertBool "a publication ID is rejected as a revision ID" (isLeft (KindID.parseText @"rev" (KindID.toText publication)))
          (sequenceNumber <$> revisionSequence 1) @?= Just 1
          revisionSequence 0 @?= Nothing
      ]

fixture :: FilePath
fixture = "test/fixtures/manifest-bundle"

verifyFile :: ManifestFile -> IO ()
verifyFile file = do
  contents <- Bytes.readFile (fixture </> "files" </> Text.unpack (pathText file.path))
  hashBytes contents @?= file.sha256Digest
  toInteger (sizeBytes file.size) @?= toInteger (Bytes.length contents)

requireRight :: (Show a) => Either a b -> IO b
requireRight = either (assertFailure . show) pure

requireJust :: Maybe a -> IO a
requireJust = maybe (assertFailure "Expected a valid fixture value") pure
