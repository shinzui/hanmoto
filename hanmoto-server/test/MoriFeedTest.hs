-- | Plan 6 M2 acceptance: the least-privilege association feed and resolver.
--
-- The served responses are compared, after replacing identities, times and
-- cursors with stable placeholders, against the consumer fixture at
-- tests/fixtures/mori-association-feed/v1.json. Set HANMOTO_ACCEPT_FIXTURES=1
-- to rewrite it after an intended contract change.
module Main (main) where

import AssociationFixture
import Control.Monad (forM_, when)
import Data.Aeson (Value (..), eitherDecodeFileStrict, object, toJSON, (.=))
import Data.Aeson.Encode.Pretty (Config (..), Indent (..), defConfig, encodePretty')
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (newIORef)
import Data.KindID qualified as KindID
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication
import Hanmoto.Api.Result (Outcome (..))
import Hanmoto.Client (publicationClient, serviceClient)
import Hanmoto.Indexing.Api
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Manifest (defaultManifestLimits, digestText, hashBytes)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Management (Management (..), storedAssociation)
import Hanmoto.Server.Mori (MoriProjects (..), ProjectResolution (..))
import Hasql.Connection.Settings qualified as Settings
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Network.Wai.Handler.Warp (testWithApplication)
import Relay.Pagination (Connection (..), Edge (..), PageInfo (..))
import Relay.Pagination.Servant (forwardPage, noPageArgs)
import Servant.Client (BaseUrl (..), ClientM, Scheme (..), mkClientEnv, runClientM)
import Servant.Health (ProbeVerdict (..))
import Servant.Types.SourceT (source)
import System.Environment (lookupEnv)
import System.IO.Temp (withSystemTempDirectory)
import Test.Tasty (defaultMain)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

fixturePath :: FilePath
fixturePath = "../tests/fixtures/mori-association-feed/v1.json"

main :: IO ()
main = withHanmotoSuite $ \database ->
  defaultMain $
    testCase "an indexer pages association changes, resumes, sees tombstones and resolves revisions" $
      withFreshResourceStoresSameDatabaseWithConnection database $ \connection ((_, StoreRunner runStore), _) ->
        withSystemTempDirectory "hanmoto-mori-feed" $ \root -> do
          roles <- newIORef Map.empty
          publishers <- newIORef (Map.fromList [("mori://fixture/kikan", Set.fromList [owner])])
          let publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 100_000
              mori = MoriProjects (\reference -> pure (if reference == "mori://fixture/kikan" then ProjectCanonical reference else ProjectUnknown))
              settings = Management (fixtureAuthority roles publishers) publisher runStore "https://shell.fixture" Nothing Nothing Nothing (storedAssociation runStore) [] mori Nothing
          testWithApplication (mkAppWithManagement settings (pure Healthy) (pure Healthy)) $ \port -> do
            manager <- newManager defaultManagerSettings
            let environment = mkClientEnv manager (BaseUrl Http "127.0.0.1" port "")
            exercise (\request -> runClientM request environment >>= either (assertFailure . show) pure)

exercise :: (forall a. ClientM a -> IO a) -> IO ()
exercise call = do
  let api = publicationClient . KindID.toText
      create title = do
        identity <- KindID.genKindID @"pub"
        _ <- call ((api identity).create ownerToken Nothing (Just ("create:" <> title)) (PublicationDraft title Nothing Nothing)) >>= success
        pure identity
      publish identity key contents association = do
        let digest = digestText (hashBytes (Lazy.fromStrict contents))
            draft = ManifestDraft Nothing [ManifestEntry "index.html" digest (fromIntegral (Bytes.length contents)) "text/html"]
        prepared <- call ((api identity).prepare ownerToken Nothing (Just key) draft) >>= success
        forM_ prepared.missing $ \missing ->
          call ((api identity).upload prepared.uploadId missing ownerToken Nothing (Just key) (source [UploadBytes contents])) >>= success
        call ((api identity).publish ownerToken Nothing (Just key) (PublishRequest prepared.uploadId Nothing Nothing True association)) >>= success
      feed token cursor size = call (serviceClient.indexing.changes token Nothing (forwardPage size cursor))
      resolve project slug pinned = call (serviceClient.indexing.resolve indexerToken Nothing project slug pinned) >>= success
      walk cursor collected = do
        page <- feed indexerToken cursor 2 >>= pageSuccess
        let next = collected <> map (.node) page.edges
        if page.pageInfo.hasNextPage
          then walk page.pageInfo.endCursor next
          else pure (next, page.pageInfo.endCursor)

  -- Report has two revisions; its first is withdrawn after the second becomes current.
  report <- create "Report"
  first <- publish report "report-1" "<p>Report one</p>" (Just (AssociationRequest "mori://fixture/kikan" "report"))
  second <- publish report "report-2" "<p>Report two</p>" Nothing
  _ <- call ((api report).withdraw (revisionText first) ownerToken Nothing (Just "withdraw-first") (WithdrawRequest "Superseded" Nothing)) >>= success
  -- Brief is associated, then dissociated.
  brief <- create "Brief"
  briefRevision <- publish brief "brief-1" "<p>Brief</p>" (Just (AssociationRequest "mori://fixture/kikan" "brief"))
  _ <- call ((api brief).dissociate ownerToken Nothing (Just "dissociate-brief")) >>= success
  -- Draft is associated, then erased.
  draft <- create "Draft"
  _ <- publish draft "draft-1" "<p>Draft</p>" (Just (AssociationRequest "mori://fixture/kikan" "draft"))
  _ <- call ((api draft).erase ownerToken Nothing (Just "erase-draft")) >>= success

  -- Only the indexer reads the feed.
  feed ownerToken Nothing 10 >>= \case
    PageForbidden problem -> outcomeCode (Forbidden problem :: Outcome ()) @?= "permission_denied"
    _ -> assertFailure "Expected the owner to be denied the association feed"
  (entries, cursor) <- walk Nothing []
  assertBool "the walk spans at least two pages" (length entries > 2)
  map (\entry -> (entry.publication, entry.state, entry.slug)) entries
    @?= [ (KindID.toText report, Associated, Just "report"),
          (KindID.toText report, Associated, Just "report"),
          (KindID.toText brief, Associated, Just "brief"),
          (KindID.toText brief, Dissociated, Just "brief"),
          (KindID.toText draft, Erased, Nothing)
        ]
  map (.currentSequence) entries @?= [Just first.sequence, Just second.sequence, Just 1, Just 1, Nothing]
  -- Replaying from the start returns the same entries.
  (replayed, _) <- walk Nothing []
  replayed @?= entries

  -- The cursor resumes after the last change seen.
  later <- create "Later"
  _ <- publish later "later-1" "<p>Later</p>" (Just (AssociationRequest "mori://fixture/kikan" "later"))
  resumed <- feed indexerToken cursor 10 >>= pageSuccess
  map (\edge -> (edge.node.publication, edge.node.state)) resumed.edges @?= [(KindID.toText later, Associated)]

  -- Resolution: current, pinned, a withdrawn pin while current is elsewhere, and unknown.
  current <- resolve "mori://fixture/kikan" "report" Nothing
  current.revision @?= Just second.revision
  current.viewerUrl @?= Just second.viewerUrl
  pinned <- resolve "mori://fixture/kikan" "report" (Just second.sequence)
  pinned.current @?= Just True
  withdrawn <- resolve "mori://fixture/kikan" "report" (Just first.sequence)
  withdrawn.status @?= Withdrawn
  withdrawn.revision @?= Just first.revision
  withdrawn.viewerUrl @?= Nothing
  missingPin <- resolve "mori://fixture/kikan" "report" (Just 99)
  missingPin.status @?= Unknown
  unassociated <- resolve "mori://fixture/kikan" "brief" Nothing
  unassociated @?= AssociationResolution Unknown Nothing Nothing Nothing Nothing Nothing Nothing
  erased <- resolve "mori://fixture/kikan" "draft" Nothing
  erased.status @?= Unknown
  call (serviceClient.indexing.resolve indexerToken Nothing "mori://fixture/kikan" "report" (Just 0)) >>= assertProblem "revision_number"
  call (serviceClient.indexing.resolve ownerToken Nothing "mori://fixture/kikan" "report" Nothing) >>= assertProblem "permission_denied"

  -- The indexer relation grants nothing on publications.
  call ((api report).detail indexerToken Nothing) >>= assertProblem "permission_denied"
  call ((api report).viewGrant second.revision indexerToken Nothing) >>= assertProblem "permission_denied"
  call ((api report).history indexerToken Nothing noPageArgs Nothing) >>= \case
    PageForbidden _ -> pure ()
    _ -> assertFailure "Expected the indexer to be denied history"
  catalog <- call (serviceClient.management.list indexerToken Nothing noPageArgs Nothing Nothing Nothing Nothing) >>= pageSuccess
  catalog.edges @?= []
  call ((api report).retitle indexerToken Nothing (Just "indexer-retitle") (PublicationDraft "Taken" Nothing Nothing)) >>= assertProblem "permission_denied"
  call ((api report).associate indexerToken Nothing (Just "indexer-move") (AssociationRequest "mori://fixture/kikan" "taken")) >>= assertProblem "permission_denied"
  call ((api report).dissociate indexerToken Nothing (Just "indexer-dissociate")) >>= assertProblem "permission_denied"
  call ((api report).createShare indexerToken Nothing (Just "indexer-share") (ShareDraft Internal Nothing True Nothing Nothing)) >>= assertProblem "permission_denied"

  -- The consumer fixture matches the served responses.
  let identities =
        Map.fromList
          [ (KindID.toText report, "<publication:report>"),
            (KindID.toText brief, "<publication:brief>"),
            (KindID.toText draft, "<publication:draft>"),
            (first.revision, "<revision:report-1>"),
            (second.revision, "<revision:report-2>"),
            (briefRevision.revision, "<revision:brief-1>")
          ]
      served =
        object
          [ "feed" .= map toJSON entries,
            "resolve"
              .= object
                [ "current" .= current,
                  "pinned" .= pinned,
                  "withdrawnPin" .= withdrawn,
                  "unknown" .= unassociated
                ]
          ]
      normalized = placeholders identities served
  accept <- lookupEnv "HANMOTO_ACCEPT_FIXTURES"
  when (isJust accept) $
    Lazy.writeFile fixturePath (encodePretty' defConfig {confIndent = Spaces 2, confCompare = compare} normalized <> "\n")
  expected <- eitherDecodeFileStrict fixturePath >>= either assertFailure pure
  normalized @?= expected
  where
    revisionText result = result.revision

-- | Replace identities and every time with stable placeholders.
placeholders :: Map.Map Text Text -> Value -> Value
placeholders identities = go
  where
    go = \case
      Object fields -> Object (KeyMap.mapWithKey field fields)
      Array values -> Array (fmap go values)
      String text -> String (replace text)
      other -> other
    field key value
      | key == "recordedAt" = String "<time>"
      | otherwise = go value
    replace text = Map.foldrWithKey Text.replace text identities
