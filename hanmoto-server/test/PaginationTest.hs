{-# LANGUAGE MultilineStrings #-}

module Main (main) where

import Control.Monad (replicateM)
import Data.Aeson (Value, eitherDecode, object, toJSON, (.=))
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy.Char8 qualified as Lazy
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (sort, sortOn)
import Data.Ord (Down (..))
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (UTCTime, addUTCTime)
import Hanmoto.Administration.Api qualified as Admin
import Hanmoto.Api (ServiceApi (..))
import Hanmoto.Api.Page (PageOutcome (..))
import Hanmoto.Api.Publication
import Hanmoto.Api.Result (Outcome (Success))
import Hanmoto.Client (collectionClient, publicationClient, serviceClient)
import Hanmoto.Collection.Activity qualified as CA
import Hanmoto.Collection.Api qualified as C
import Hanmoto.Collection.Store qualified as Collections
import Hanmoto.Migrations.TestSupport (withHanmotoSuite)
import Hanmoto.Publication.Grant qualified as Grant
import Hanmoto.Publication.Identity (PublicationId)
import Hanmoto.Publication.Manifest (defaultManifestLimits)
import Hanmoto.Publication.Revision (CommandActor (..), PublicationMetadata (..), PublicationMutation (..), operationKey)
import Hanmoto.Publication.Storage.Filesystem (filesystemReader, filesystemWriter)
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Publication.Store (submitPublication)
import Hanmoto.Server.App (mkAppWithManagement)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management (AssociationLookup (..), Management (..), ViewGrantConfig (..))
import Hanmoto.Server.Mori (unavailableMori)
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
import Relay.Pagination (Connection (..), Direction (..), Edge (..), PageInfo (..), PageRequest (..))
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
        collections <- replicateM 45 (KindID.genKindID @"col")
        ids <- replicateM 45 (KindID.genKindID @"pub")
        history <- KindID.genKindID @"pub"
        key <- maybe (assertFailure "invalid fixture operation key") pure (operationKey "pagination")
        signer <- either (assertFailure . show) pure (Grant.newSigner "fixture" (Bytes.replicate 32 1))
        domain <- maybe (assertFailure "invalid fixture content domain") pure (Grant.contentDomain "content.fixture")
        let time = read "2026-11-27 12:00:00 UTC" :: UTCTime
            stamp index = addUTCTime (fromIntegral (index `div` 23)) time
            title index | index `mod` 3 == 0 = "Needle% title" :: Text
            title _ = "NeedleX title"
            rows = zip3 ids (map stamp ([0 ..] :: [Int])) (map title [0 .. length ids - 1])
            grantedPublications = Set.fromList [identifier | (index, identifier) <- zip [0 :: Int ..] ids, even index]
            grantedCollections = Set.fromList [identifier | (index, identifier) <- zip [0 :: Int ..] collections, even index]
            catalogValues = [object ["id" .= KindID.toText identifier, "updated" .= updated, "title" .= name] | (identifier, updated, name) <- rows]
            publisher = Publisher (filesystemReader root) (filesystemWriter root) (Settings.connectionString connection) defaultManifestLimits 100_000
            principal = Auth.Principal (Auth.PersonSubject "fixture") Auth.Person Nothing
            authority =
              Auth.unavailableAuthority
                { Auth.authenticate = \token -> pure (if token == "fixture" then Right principal else Left Auth.InvalidCredentials),
                  Auth.check = \_ _ _ -> pure (Right ()),
                  Auth.lookupCollections = \_ permission -> pure (Right (if permission == Auth.ViewGranted then grantedCollections else Set.fromList collections)),
                  Auth.lookup = \_ permission ->
                    pure $ Right $ case permission of
                      Auth.ViewGranted -> grantedPublications
                      Auth.ShareInternal -> Set.fromList (history : ids)
                      _ -> Set.fromList ids
                }
            grants = ViewGrantConfig (pure signer) domain 600 (pure time)
            settings = Management authority publisher runStore "https://shell.test" Nothing (Just grants) Nothing (const (pure AssociationUnavailable)) [] unavailableMori Nothing
        must (runStore (submitPublication history (CommandActor "fixture" Nothing) key (CreatePublication "fixture" (PublicationMetadata "History" Nothing)))) >>= either (assertFailure . show) (const (pure ()))
        must (runStore (runTransaction (Tx.statement (toJSON catalogValues) seedCatalog)))
        firstCollection <- maybe (assertFailure "missing collection") pure (Set.lookupMin (Set.fromList collections))
        let collectionRows = zip collections (cycle ["Board", "archive", "Cabinet"])
            activityKeys = map (Text.pack . show) [1 :: Int .. 45]
        must $ runStore $ runTransaction $ do
          mapM_ (\(c, name) -> Collections.insertCollection c name Nothing "fixture" "fixture" time) collectionRows
          mapM_ (\source -> CA.recordCollectionActivity (CA.CollectionActivityRecord firstCollection source time CA.CollectionCreated "fixture" Nothing False (object ["title" .= source]))) activityKeys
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
        let shareRows =
              [ (index, "share-" <> Text.pack (show index), stamp index, shareStatus index)
              | index <- [1 :: Int .. 36]
              ]
            shareStatus index = case index `mod` 3 of
              0 -> ShareLinkActive
              1 -> ShareLinkExpired
              _ -> ShareLinkRevoked
            expiry = \case
              ShareLinkActive -> addUTCTime 3600 time
              ShareLinkExpired -> time
              ShareLinkRevoked -> addUTCTime (-60) time
            shareValues =
              [ object
                  [ "id" .= identifier,
                    "publication" .= KindID.toText history,
                    "created" .= Just created,
                    "expires" .= expiry status,
                    "status" .= (if status == ShareLinkRevoked then "revoked" else "active" :: Text)
                  ]
              | (_, identifier, created, status) <- shareRows
              ]
                <> [object ["id" .= ("pending" :: Text), "publication" .= KindID.toText history, "expires" .= time, "status" .= ("pending" :: Text)]]
            labels =
              [ (index, "label-" <> Text.pack (show index), KindID.toText revision)
              | (index, revision) <- zip ([1 .. 36] :: [Int]) revisions
              ]
            labelValues =
              [object ["name" .= name, "revision" .= revision] | (_, name, revision) <- labels]
        must (runStore (runTransaction (Tx.statement (toJSON shareValues) seedShares)))
        must (runStore (runTransaction (Tx.statement (object ["publication" .= KindID.toText history, "labels" .= labelValues]) seedLabels)))
        must (runStore (runTransaction (Tx.statement (KindID.toText history) seedActivity)))
        activityOrder <- must (runStore (runTransaction (Tx.statement (KindID.toText history) readActivityOrder)))
        must (runStore (runTransaction (Tx.statement () seedAdminTombstone)))
        adminOrder <- must (runStore (runTransaction (Tx.statement () readAdminOrder)))
        testWithApplication (mkAppWithManagement settings (pure Healthy) (pure Healthy)) $ \port -> do
          manager <- newManager defaultManagerSettings
          let client = mkClientEnv manager (BaseUrl Http "127.0.0.1" port "")
              token = Just "Bearer fixture"
              collectionList = collectionListWith Nothing
              collectionListWith relation ordering page = must (runClientM (serviceClient.collections.list token Nothing page relation Nothing ordering) client)
              collectionKey row = (Text.toLower row.title, row.collection)
              collectionActivity request = must (runClientM ((collectionClient (KindID.toText firstCollection)).activity token Nothing (clientPage request)) client) >>= pageSuccess
              list = listWith Nothing
              listWith relation page query = must (runClientM (serviceClient.management.list token Nothing page Nothing relation query Nothing) client) >>= pageSuccess
              historyClient include request =
                must (runClientM ((publicationClient (KindID.toText history)).history token Nothing (clientPage request) include) client)
                  >>= pageSuccess
              order (identifier, updated, _) = (Down updated, KindID.toText identifier)
              actual row = (Down row.updatedAt, row.publication)
              api = publicationClient (KindID.toText history)
              shares page status = must (runClientM (api.listShares token Nothing page status) client) >>= pageSuccess
              creatorShares page status = must (runClientM (serviceClient.shares token Nothing page Nothing status) client) >>= pageSuccess
              adminShares page status = must (runClientM (serviceClient.administration.shares token Nothing page status Nothing Nothing Nothing) client) >>= pageSuccess
              labelPage page = must (runClientM (api.listLabels token Nothing page) client) >>= pageSuccess
              activities page = must (runClientM (api.activity token Nothing page []) client) >>= pageSuccess
              adminPage page status owner query = must (runClientM (serviceClient.administration.publications token Nothing page status owner query) client) >>= pageSuccess
              shareOrder (_, identifier, created, _) = (Down created, identifier)
              shareKey row = (Down row.createdAt, row.share)
              allSequences = [105, 104 .. 1]
          defaultMain $
            testGroup
              "management Relay pagination"
              [ testConformance "collections with tied update times" (defaultConformanceConfig 20) id (\request -> fmap (.collection) <$> (collectionList Nothing (clientPage request) >>= pageSuccess)) (pure (sort (map KindID.toText collections))),
                testConformance
                  "collections with mixed case and tied titles"
                  (defaultConformanceConfig 20)
                  id
                  (\request -> fmap collectionKey <$> (collectionList (Just C.SortTitle) (clientPage request) >>= pageSuccess))
                  (pure (sort [(Text.toLower name, KindID.toText c) | (c, name) <- collectionRows])),
                testConformance
                  "granted collections walk only allowed titles"
                  (defaultConformanceConfig 3)
                  id
                  (\request -> fmap collectionKey <$> (collectionListWith (Just Granted) (Just C.SortTitle) (clientPage request) >>= pageSuccess))
                  (pure (sort [(Text.toLower name, KindID.toText c) | (index, (c, name)) <- zip [0 :: Int ..] collectionRows, even index])),
                testCase "suggestions break title ties by ID and flag only additional matches" $ do
                  let boardIds = sort [KindID.toText c | (c, "Board") <- collectionRows]
                      suggest limit = must (runClientM (serviceClient.collections.suggestions token Nothing (Just "boa") Nothing limit) client)
                      expected count = Success (C.CollectionSuggestions [C.CollectionSuggestion cid "Board" "fixture" | cid <- take count boardIds] (length boardIds > count))
                  suggest Nothing >>= (@?= expected 10)
                  suggest (Just 15) >>= (@?= expected 15)
                  suggest (Just 20) >>= (@?= expected 20),
                testCase "a title cursor cannot resume the default collection order" $ do
                  titles <- collectionList (Just C.SortTitle) (forwardPage 20 Nothing) >>= pageSuccess
                  collectionList Nothing (forwardPage 20 titles.pageInfo.endCursor) >>= \case
                    PageInvalid problem -> problem.code @?= "invalid_cursor"
                    _ -> assertFailure "expected a rejected title cursor",
                testConformance "collection activity with tied times" (defaultConformanceConfig 20) id (\request -> fmap (.title) <$> collectionActivity request) (pure (map Just activityKeys)),
                testConformance
                  "publication list walks tied update times"
                  (defaultConformanceConfig 20)
                  id
                  (\request -> fmap actual <$> list (clientPage request) Nothing)
                  (pure (sort (map order rows))),
                testConformance
                  "granted publications walk allowed title matches"
                  (defaultConformanceConfig 3)
                  id
                  (\request -> fmap actual <$> listWith (Just Granted) (clientPage request) (Just "needle%"))
                  (pure (sort [order row | (index, row@(_, _, name)) <- zip [0 :: Int ..] rows, even index, name == "Needle% title"])),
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
                testConformance
                  "share links walk tied activation times"
                  (defaultConformanceConfig 7)
                  id
                  (\request -> fmap shareKey <$> shares (clientPage request) Nothing)
                  (pure (sort (map shareOrder shareRows))),
                testCase "share lifecycle filters exclude pending links" $
                  mapM_
                    ( \status -> do
                        response <- shares (forwardPage 100 Nothing) (Just (FilterShareStatus status))
                        let expected = sortOn shareOrder [row | row@(_, _, _, value) <- shareRows, value == status]
                        map (\edge -> (edge.node.share, edge.node.status)) response.edges
                          @?= [(identifier, status) | (_, identifier, _, _) <- expected]
                    )
                    [ShareLinkActive, ShareLinkExpired, ShareLinkRevoked],
                testCase "both share collections use the server clock and preserve revocation after expiry" $
                  mapM_
                    ( \(collection, status) -> do
                        response <- collection (forwardPage 100 Nothing) (Just (FilterShareStatus status))
                        let expected = sortOn shareOrder [row | row@(_, _, _, value) <- shareRows, value == status]
                        map (\edge -> (edge.node.share, edge.node.status)) response.edges
                          @?= [(identifier, status) | (_, identifier, _, _) <- expected]
                    )
                    [(collection, status) | collection <- [creatorShares, adminShares], status <- [ShareLinkActive, ShareLinkExpired, ShareLinkRevoked]],
                testConformance
                  "labels page in name order and hide withdrawn revisions"
                  (defaultConformanceConfig 7)
                  id
                  (\request -> fmap (.label) <$> labelPage (clientPage request))
                  (pure (sort [name | (index, name, _) <- labels, index `mod` 4 /= 0])),
                testConformance
                  "activity walks tied timestamps with stable cursors"
                  (defaultConformanceConfig 2)
                  id
                  (\request -> fmap (.activity) <$> activities (clientPage request))
                  (pure activityOrder),
                testConformance
                  "administrator catalog includes the entire deployment"
                  (defaultConformanceConfig 20)
                  id
                  (\request -> fmap (.publication) <$> adminPage (clientPage request) Nothing Nothing Nothing)
                  (pure adminOrder),
                testCase "administrator filters limit the result without exposing erased metadata" $ do
                  erased <- adminPage (forwardPage 100 Nothing) (Just Admin.CatalogErased) Nothing Nothing
                  map (\edge -> (edge.node.status, edge.node.title, edge.node.description)) erased.edges @?= [("erased", Nothing, Nothing)]
                  owned <- adminPage (forwardPage 100 Nothing) (Just Admin.CatalogArchived) (Just "archive-owner") (Just "Archive")
                  map (\edge -> (edge.node.publication, edge.node.title)) owned.edges @?= [("archived-fixture", Just "Archive sample")],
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

seedShares :: Statement Value ()
seedShares =
  preparable
    """
    INSERT INTO hanmoto.share_links
       (share_id, publication_id, creator, operation_key, request_digest, audience,
        expires_at, status, created_at)
    SELECT id, publication, 'fixture', id, 'request', 'Internal', expires, status, created
    FROM jsonb_to_recordset($1) AS sample(id text, publication text, expires timestamptz, status text, created timestamptz)
    """
    (Enc.param (Enc.nonNullable Enc.jsonb))
    Dec.noResult

seedLabels :: Statement Value ()
seedLabels =
  preparable
    """
    WITH labels AS (
      SELECT name, revision FROM jsonb_to_recordset($1->'labels') AS input(name text, revision text)
    ), inserted AS (
      INSERT INTO hanmoto.label_names (publication_id, label_name, label_id)
      SELECT $1->>'publication', name, name FROM labels
    )
    UPDATE hanmoto.publication_state SET state = jsonb_set(state, '{labels}', (
      SELECT jsonb_object_agg(name, revision) FROM labels
    ))
    WHERE publication_id = $1->>'publication'
    """
    (Enc.param (Enc.nonNullable Enc.jsonb))
    Dec.noResult

seedActivity :: Statement Text ()
seedActivity =
  preparable
    """
    INSERT INTO hanmoto.publication_activity (publication_id, source_key, kind, actor, recorded_at)
    SELECT $1, 'test:' || item, 'retitled', 'fixture', '2026-11-27T12:00:00Z'::timestamptz
    FROM generate_series(1,7) item
    """
    (Enc.param (Enc.nonNullable Enc.text))
    Dec.noResult

readActivityOrder :: Statement Text [Text]
readActivityOrder =
  preparable
    """
    SELECT activity_id::text FROM hanmoto.publication_activity WHERE publication_id = $1
    ORDER BY recorded_at DESC, activity_id ASC
    """
    (Enc.param (Enc.nonNullable Enc.text))
    (Dec.rowList (Dec.column (Dec.nonNullable Dec.text)))

seedAdminTombstone :: Statement () ()
seedAdminTombstone =
  preparable
    """
    INSERT INTO hanmoto.publication_catalog
      (publication_id, title, status, owner, created_at, updated_at, revision_count)
    VALUES
      ('erased-fixture', NULL, 'erased', NULL, now(), now(), 0),
      ('archived-fixture', 'Archive sample', 'archived', 'archive-owner', now(), now(), 0)
    """
    Enc.noParams
    Dec.noResult

readAdminOrder :: Statement () [Text]
readAdminOrder =
  preparable
    "SELECT publication_id FROM hanmoto.publication_catalog ORDER BY updated_at DESC, publication_id ASC"
    Enc.noParams
    (Dec.rowList (Dec.column (Dec.nonNullable Dec.text)))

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
