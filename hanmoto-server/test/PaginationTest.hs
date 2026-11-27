{-# LANGUAGE MultilineStrings #-}

module Main (main) where

import Control.Monad (replicateM)
import Data.Aeson (Value, eitherDecode, object, toJSON, (.=))
import Data.ByteString.Lazy.Char8 qualified as Lazy
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (sort)
import Data.Ord (Down (..))
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime, addUTCTime)
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication
import Hanmoto.Client (publicationClient, serviceClient)
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Identity (PublicationId)
import Hanmoto.Publication.Manifest (defaultManifestLimits)
import Hanmoto.Publication.Revision (CommandActor (..), PublicationMetadata (..), PublicationMutation (..), operationKey)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Publication.Store (submitPublication)
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management (AssociationLookup (..), Management (..))
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Keiro.Test.Postgres (StoreRunner (..), withFreshResourceStoresSameDatabaseWithConnection)
import Kiroku.Store.Transaction (runTransaction)
import Network.HTTP.Client (defaultManagerSettings, newManager)
import Network.HTTP.Client qualified as HTTP
import Network.HTTP.Types (status400)
import Network.Wai.Handler.Warp (testWithApplication)
import Relay.Pagination (Connection (..), Direction (..), Edge (..), PageRequest (..))
import Relay.Pagination.Conformance (defaultConformanceConfig)
import Relay.Pagination.Conformance.Tasty (testConformance)
import Relay.Pagination.Servant (ClientPage, RelayPageError (..), backwardPage, forwardPage)
import Servant.Client (BaseUrl (..), Scheme (Http), mkClientEnv, runClientM)
import Servant.Health (ProbeVerdict (Healthy))
import System.Environment (getEnvironment)
import System.Exit (ExitCode (..))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (env), proc, readCreateProcessWithExitCode)
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertFailure, testCase, (@?=))

main :: IO ()
main =
  withHanmotoSuite $ \fixture ->
    withFreshResourceStoresSameDatabaseWithConnection fixture $ \connection ((_, StoreRunner runStore), _) ->
      withSystemTempDirectory "hanmoto-pagination" $ \root -> do
        ids <- replicateM 45 (KindID.genKindID @"pub")
        history <- KindID.genKindID @"pub"
        key <- maybe (assertFailure "invalid fixture operation key") pure (operationKey "pagination")
        let time = read "2026-11-27 12:00:00 UTC" :: UTCTime
            stamp index = addUTCTime (fromIntegral (index `div` 23)) time
            title index | index `mod` 3 == 0 = "Needle% title" :: Text
            title _ = "NeedleX title"
            rows = zip3 ids (map stamp ([0 ..] :: [Int])) (map title [0 .. length ids - 1])
            catalogValues = [object ["id" .= KindID.toText identifier, "updated" .= updated, "title" .= name] | (identifier, updated, name) <- rows]
            publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 100_000
            principal = Auth.Principal (Auth.PersonSubject "fixture") Auth.Person Nothing
            authority =
              Auth.unavailableAuthority
                { Auth.authenticate = \token -> pure (if token == "fixture" then Right principal else Left Auth.InvalidCredentials),
                  Auth.check = \_ _ _ -> pure (Right ()),
                  Auth.lookup = \_ _ -> pure (Right (Set.fromList ids))
                }
            settings = Management authority publisher runStore "https://shell.test" Nothing Nothing Nothing (const (pure AssociationUnavailable)) []
        must (runStore (submitPublication history (CommandActor "fixture" Nothing) key (CreatePublication "fixture" (PublicationMetadata "History" Nothing)))) >>= either (assertFailure . show) (const (pure ()))
        must (runStore (runTransaction (Tx.statement (toJSON catalogValues) seedCatalog)))
        revisions <- replicateM 105 (KindID.genKindID @"rev")
        let historyRows =
              [ object
                  [ "id" .= KindID.toText revision,
                    "publication" .= KindID.toText history,
                    "sequence" .= sequenceNumber,
                    "published" .= time,
                    "withdrawn" .= (if sequenceNumber `mod` 4 == 0 then Just time else Nothing)
                  ]
              | (sequenceNumber, revision) <- zip ([1 ..] :: [Int64]) revisions
              ]
        must (runStore (runTransaction (Tx.statement (toJSON historyRows) seedRevisions)))
        testWithApplication (mkAppWithManagement settings (pure Healthy) (pure Healthy)) $ \port -> do
          manager <- newManager defaultManagerSettings
          let client = mkClientEnv manager (BaseUrl Http "127.0.0.1" port "")
              token = Just "Bearer fixture"
              list page query = must (runClientM (serviceClient.management.list token Nothing page Nothing Nothing query) client) >>= pageSuccess
              historyClient include request =
                must (runClientM ((publicationClient (KindID.toText history)).history token Nothing (clientPage request) include) client)
                  >>= pageSuccess
              order (identifier, updated, _) = (Down updated, KindID.toText identifier)
              actual row = (Down row.updatedAt, row.publication)
              allSequences = [105, 104 .. 1]
          defaultMain $
            testGroup
              "management Relay pagination"
              [ testConformance
                  "publication list walks tied update times"
                  (defaultConformanceConfig 20)
                  id
                  (\request -> fmap actual <$> list (clientPage request) Nothing)
                  (pure (sort (map order rows))),
                testCase "title fragment matches literal wildcard characters" $ do
                  response <- list (forwardPage 100 Nothing) (Just "needle%")
                  map (actual . (.node)) response.edges @?= sort (map order (filter (\(_, _, name) -> name == "Needle% title") rows)),
                testCase "unknown status produces a typed Relay error" $ do
                  request <- HTTP.parseRequest ("http://127.0.0.1:" <> show port <> "/v1/publications?status=bogus")
                  reply <- HTTP.httpLbs (request {HTTP.requestHeaders = [("Authorization", "Bearer fixture")]}) manager
                  HTTP.responseStatus reply @?= status400
                  invalid <- either assertFailure pure (eitherDecode @RelayPageError (HTTP.responseBody reply))
                  invalid.code @?= "invalid_filter"
                  invalid.parameter @?= Just "status",
                testConformance
                  "revision history includes withdrawn by default"
                  (defaultConformanceConfig 20)
                  Down
                  (\request -> fmap (.sequence) <$> historyClient Nothing request)
                  (pure allSequences),
                testConformance
                  "revision history can exclude withdrawn rows"
                  (defaultConformanceConfig 20)
                  Down
                  (\request -> fmap (.sequence) <$> historyClient (Just False) request)
                  (pure (filter ((/= 0) . (`mod` 4)) allSequences)),
                testCase "CLI writes all revision pages as one array" $
                  assertCliHistory port history allSequences
              ]

clientPage :: PageRequest -> ClientPage
clientPage request = case request.direction of
  Forward -> forwardPage request.pageSize request.cursor
  Backward -> backwardPage request.pageSize request.cursor

pageSuccess :: PageOutcome a -> IO (Connection a)
pageSuccess (PageOk value) = pure value
pageSuccess _ = assertFailure "expected a valid Relay connection"

must :: (Show e) => IO (Either e a) -> IO a
must action = action >>= either (assertFailure . show) pure

seedCatalog :: Statement Value ()
seedCatalog =
  preparable
    """
    INSERT INTO hanmoto.publication_catalog
        (publication_id, title, status, owner, created_at, updated_at, revision_count)
    SELECT id, title, 'active', 'fixture', updated, updated, 0
    FROM jsonb_to_recordset($1) AS sample(id text, title text, updated timestamptz)
    """
    (Enc.param (Enc.nonNullable Enc.jsonb))
    Dec.noResult

seedRevisions :: Statement Value ()
seedRevisions =
  preparable
    """
    INSERT INTO hanmoto.publication_revisions
       (publication_id, sequence, revision_id, digest, author, published_at, withdrawn_at)
    SELECT publication, sequence, id, 'digest', 'fixture', published, withdrawn
    FROM jsonb_to_recordset($1) AS sample(publication text, sequence bigint, id text, published timestamptz, withdrawn timestamptz)
    """
    (Enc.param (Enc.nonNullable Enc.jsonb))
    Dec.noResult

assertCliHistory :: Int -> PublicationId -> [Int64] -> IO ()
assertCliHistory port publication expected = do
  environment <- getEnvironment
  let overrides = [("HANMOTO_ENDPOINT", "http://127.0.0.1:" <> show port), ("HANMOTO_TOKEN", "fixture")]
      command = (proc "hanmoto" ["revisions", "--publication", Text.unpack (KindID.toText publication)]) {env = Just (overrides <> filter (\(name, _) -> name `notElem` map fst overrides) environment)}
  (status, output, failure) <- readCreateProcessWithExitCode command ""
  case status of
    ExitSuccess -> do
      revisions <- either assertFailure pure (eitherDecode @[RevisionView] (Lazy.pack output))
      map (.sequence) revisions @?= expected
    ExitFailure _ -> assertFailure failure
