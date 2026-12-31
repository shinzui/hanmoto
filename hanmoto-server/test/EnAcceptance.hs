module EnAcceptance (exerciseEn, exercisePreviousSchema) where

import Control.Monad (forM_, replicateM, replicateM_)
import Data.Aeson (Value (Null), eitherDecode, encode, object, withObject, (.:), (.=))
import Data.Aeson qualified
import Data.Aeson.Types (parseEither)
import Data.ByteString.Char8 qualified as Bytes
import Data.KindID qualified as KindID
import Data.List (sort)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import GHC.Clock (getMonotonicTimeNSec)
import Hanmoto.Publication.Identity (CollectionId, PublicationId)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.En (bindEn)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (status200)
import Relay.Pagination (Connection (..), Direction (..), Edge (..), PageRequest (..))
import Relay.Pagination.Conformance (checkConformance, conformancePassed, defaultConformanceConfig, renderConformanceReport)
import System.IO (hPutStrLn, stderr)
import Test.Tasty.HUnit (assertBool, assertEqual, assertFailure, (@?=))

-- Run only against a dedicated En deployment with the Hanmoto schema loaded.
exerciseEn :: String -> String -> IO ()
exerciseEn url key = do
  base <- Http.parseRequest url
  manager <- Http.newManager Http.defaultManagerSettings
  publication <- KindID.genKindID @"pub"
  otherPublications <- replicateM 100 (KindID.genKindID @"pub")
  let endpoint = base {Http.requestHeaders = [("Authorization", "Bearer " <> Bytes.pack key)]}
      authority = bindEn manager endpoint Auth.unavailableAuthority
      owner = Auth.PersonSubject "owner"
      reader = Auth.PersonSubject "reader"
      administrator = Auth.PersonSubject "administrator"
      teamAdmin = Auth.PersonSubject "team-administrator"
      operator = Auth.AgentSubject "operator"
      user who = Auth.Principal who Auth.Person Nothing
      agent = Auth.Principal operator (Auth.Agent (Auth.OwnedBy owner)) (Just "session")
      resource = Auth.ExistingPublication publication
      create = Auth.NewPublication publication
      ownerWrites = [Auth.PutRelation owner Auth.Owner, Auth.PutRelation operator Auth.Editor, Auth.LinkPolicy]
      transfer = [Auth.RemoveRelation owner Auth.Owner, Auth.PutRelation reader Auth.Owner]
      adminTeam = object ["kind" .= ("set" :: Text), "objectType" .= ("team" :: Text), "objectId" .= ("readers" :: Text), "relation" .= ("administrator_member" :: Text)]
      viewers = ["viewer-" <> Text.pack (show index) | index <- [1 :: Int .. 45]]
      seed =
        [ tuple (ref "publication_policy" "hanmoto") "creator" (subject "agent" "operator"),
          tuple (ref "publication_policy" "hanmoto") "administrator" (subject "person" "administrator"),
          tuple (ref "publication_policy" "hanmoto") "administrator" adminTeam,
          tuple (ref "team" "readers") "administrator_member" (subject "person" "team-administrator"),
          tuple (ref "team" "readers") "member" (subject "person" "reader"),
          tuple (ref "team" "readers") "member" (subject "agent" "operator"),
          tuple (ref "project" "fixture/kikan") "publisher" (subject "agent" "operator"),
          tuple (ref "publication_policy" "hanmoto") "indexer" (subject "agent" "mori-indexer"),
          tuple (ref "publication_policy" "hanmoto") "event_reader" (subject "agent" "event-reader"),
          tuple (ref "publication_policy" "hanmoto") "team" (subject "team" "readers"),
          tuple (ref "publication_policy" "hanmoto") "member" (subject "person" "direct-member"),
          tuple (ref "publication_policy" "hanmoto") "enroller" (subject "person" "enroller"),
          tuple (ref "project" "fixture/kikan") "publisher" (object ["kind" .= ("set" :: Text), "objectType" .= ("team" :: Text), "objectId" .= ("readers" :: Text), "relation" .= ("member" :: Text)])
        ]
          <> [tuple (ref "publication" (KindID.toText pub)) "viewer" (subject "person" "reader") | pub <- otherPublications]
          <> [tuple (ref "publication" (KindID.toText publication)) "viewer" (subject "person" viewer) | viewer <- viewers]
          <> [tuple (ref "publication" (KindID.toText publication)) "guest" (subject "share_link" guest) | guest <- ["guest-1", "guest-2"]]
      post path body =
        endpoint
          { Http.method = "POST",
            Http.path = path,
            Http.requestHeaders = ("Content-Type", "application/json") : Http.requestHeaders endpoint,
            Http.requestBody = Http.RequestBodyLBS (encode body)
          }
      seedRequest = post "/v1/relationships" (object ["tuples" .= seed])
  reply <- Http.httpLbs seedRequest manager
  Http.responseStatus reply @?= status200
  let unauthenticated = bindEn manager base Auth.unavailableAuthority
  unauthenticated.check agent Auth.Create create >>= (@?= Left Auth.AuthorityUnavailable)
  authority.check (user reader) Auth.Create create >>= (@?= Left Auth.Denied)
  authority.check agent Auth.Create create >>= (@?= Right ())
  authority.check (user owner) Auth.View resource >>= (@?= Left Auth.Denied)
  -- A canonical Mori project is the En object project:<namespace>/<name>.
  let kikan = Auth.Project "mori://fixture/kikan"
  authority.check agent Auth.PublishInto kikan >>= (@?= Right ())
  authority.check (user reader) Auth.PublishInto kikan >>= (@?= Right ())
  authority.check (user owner) Auth.PublishInto kikan >>= (@?= Left Auth.Denied)
  authority.check agent Auth.PublishInto (Auth.Project "mori://fixture/other") >>= (@?= Left Auth.Denied)
  -- The indexer reads the association feed and holds nothing on publications.
  let moriIndexer = Auth.Principal (Auth.AgentSubject "mori-indexer") (Auth.Agent Auth.Unowned) (Just "indexer-session")
  authority.check moriIndexer Auth.Index Auth.DeploymentPolicy >>= (@?= Right ())
  authority.check agent Auth.Index Auth.DeploymentPolicy >>= (@?= Left Auth.Denied)
  authority.check (user administrator) Auth.Index Auth.DeploymentPolicy >>= (@?= Left Auth.Denied)
  authority.check moriIndexer Auth.Create create >>= (@?= Left Auth.Denied)
  let eventReader = Auth.Principal (Auth.AgentSubject "event-reader") (Auth.Agent Auth.Unowned) (Just "reader-session")
  authority.check eventReader Auth.ReadEvents Auth.DeploymentPolicy >>= (@?= Right ())
  authority.check moriIndexer Auth.ReadEvents Auth.DeploymentPolicy >>= (@?= Left Auth.Denied)
  authority.check (user administrator) Auth.ReadEvents Auth.DeploymentPolicy >>= (@?= Left Auth.Denied)
  authority.check eventReader Auth.Index Auth.DeploymentPolicy >>= (@?= Left Auth.Denied)
  authority.changeRelations publication "initialize" ownerWrites >>= (@?= Right ())
  authority.changeRelations publication "initialize" ownerWrites >>= (@?= Right ())
  let administratorPermissions = [Auth.View, Auth.ViewHistory, Auth.Manage, Auth.Erase, Auth.ShareInternal, Auth.ShareExternal]
  forM_ administratorPermissions $ \permission ->
    authority.check (user administrator) permission resource >>= (@?= Right ())
  authority.check (user administrator) Auth.Administer Auth.DeploymentPolicy >>= (@?= Right ())
  authority.check (user owner) Auth.Administer Auth.DeploymentPolicy >>= (@?= Left Auth.Denied)
  authority.holdsDirectly (user administrator) Auth.Manage publication >>= (@?= Right False)
  authority.holdsDirectly (user owner) Auth.Manage publication >>= (@?= Right True)
  let administrators page =
        authority.readAdministrators page >>= \case
          Right (Right connection) -> pure connection
          failure -> assertFailure (show failure)
  orderedAdmins <- map (.node) . (.edges) <$> administrators (PageRequest 100 Forward Nothing)
  sort orderedAdmins @?= sort [administrator, Auth.TeamMembers "readers"]
  adminWalk <- checkConformance (defaultConformanceConfig 1) id administrators orderedAdmins
  assertBool (Text.unpack (renderConformanceReport adminWalk)) (conformancePassed adminWalk)
  authority.check (user administrator) Auth.Publish resource >>= (@?= Left Auth.Denied)
  authority.checkMany (user administrator) (map (,resource) (administratorPermissions <> [Auth.Publish]))
    >>= (@?= Right (replicate (length administratorPermissions) True <> [False]))
  authority.check (user teamAdmin) Auth.Manage resource >>= (@?= Right ())
  let checkDirect =
        post "/v1/check" $
          object
            [ "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)],
              "context" .= object ["values" .= object []],
              "object" .= ref "publication" (KindID.toText publication),
              "subject" .= subject "person" "administrator",
              "permission" .= ("direct_manage" :: Text)
            ]
  direct <- Http.httpLbs checkDirect manager
  Http.responseStatus direct @?= status200
  let decision = eitherDecode (Http.responseBody direct) >>= parseEither (withObject "check" (\value -> value .: "decision" >>= withObject "decision" (.: "result")))
  decision @?= Right ("denied" :: Text)
  authority.lookup (user administrator) Auth.View >>= (@?= Right (Set.singleton publication))
  authority.linkPolicies otherPublications >>= (@?= Right ())
  authority.linkPolicies otherPublications >>= (@?= Right ())
  authority.lookup (user administrator) Auth.View >>= (@?= Right (Set.fromList (publication : otherPublications)))
  authority.lookup (user administrator) Auth.ViewGranted >>= (@?= Right Set.empty)
  authority.lookup (user reader) Auth.ViewGranted >>= (@?= Right (Set.fromList otherPublications))
  authority.check (user owner) Auth.Erase resource >>= (@?= Right ())
  authority.check agent Auth.Publish resource >>= (@?= Right ())
  authority.check agent Auth.Erase resource >>= (@?= Left Auth.Denied)
  authority.check (user reader) Auth.View resource >>= (@?= Left Auth.Denied)
  authority.changeRelations publication "team" [Auth.PutRelation (Auth.TeamMembers "readers") Auth.Viewer] >>= (@?= Right ())
  authority.check (user reader) Auth.View resource >>= (@?= Right ())
  authority.check (user reader) Auth.ViewHistory resource >>= (@?= Left Auth.Denied)
  authority.lookup (user reader) Auth.View >>= (@?= Right (Set.fromList (publication : otherPublications)))
  authority.lookup (user reader) Auth.ViewGranted >>= (@?= Right (Set.fromList (publication : otherPublications)))
  let fetch page =
        authority.readRoles publication Auth.Viewer page >>= \case
          Right (Right connection) -> pure connection
          failure -> assertFailure (show failure)
      request = PageRequest {direction = Forward, pageSize = 100, cursor = Nothing}
  canonical <- map (.node) . (.edges) <$> fetch request
  sort canonical @?= sort (Auth.TeamMembers "readers" : map Auth.PersonSubject viewers)
  forM_ [1, 7, 20] $ \size -> do
    report <- checkConformance (defaultConformanceConfig size) id fetch canonical
    assertBool (Text.unpack (renderConformanceReport report)) (conformancePassed report)
  authority.changeRelations publication "transfer" transfer >>= (@?= Right ())
  authority.changeRelations publication "transfer" transfer >>= (@?= Right ())
  authority.check (user owner) Auth.Erase resource >>= (@?= Left Auth.Denied)
  authority.check (user reader) Auth.Erase resource >>= (@?= Right ())
  exerciseMemberAccess authority manager post
  exerciseCollections authority manager post

ref :: Text -> Text -> Value
ref kind identifier = object ["objectType" .= kind, "objectId" .= identifier]

subject :: Text -> Text -> Value
subject kind identifier = object ["kind" .= ("id" :: Text), "objectType" .= kind, "objectId" .= identifier]

tuple :: Value -> Text -> Value -> Value
tuple target relation principal = object ["object" .= target, "relation" .= relation, "subject" .= principal]

person :: Text -> Auth.Principal
person name = Auth.Principal (Auth.PersonSubject name) Auth.Person Nothing

-- The team link seeded by 'exerciseEn' admits the people on that team. The arrow
-- behind it is En's, so its result comes first.
exerciseMemberAccess ::
  Auth.Authority ->
  Http.Manager ->
  (Bytes.ByteString -> Value -> Http.Request) ->
  IO ()
exerciseMemberAccess authority manager post = do
  fresh <- Auth.ExistingPublication <$> KindID.genKindID @"pub"
  let policy = ref "publication_policy" "hanmoto"
      consistent = "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)]
      direct = Auth.MemberAccess {access = True, direct = True, viaTeam = False}
      team = Auth.MemberAccess {access = True, direct = False, viaTeam = True}
      none = Auth.MemberAccess {access = False, direct = False, viaTeam = False}
      newcomer = Auth.PersonSubject "newcomer"
      refused who permission resource =
        authority.check (person who) permission resource >>= assertEqual (show (who, permission)) (Left Auth.Denied)
      raw path body = do
        reply <- Http.httpLbs (post path body) manager
        assertEqual (show (Http.responseBody reply)) status200 (Http.responseStatus reply)
        either assertFailure pure (eitherDecode @Value (Http.responseBody reply))
  authority.readMemberAccess (map Auth.PersonSubject ["direct-member", "reader", "owner"]) >>= (@?= Right [direct, team, none])
  authority.readMemberAccess [] >>= (@?= Right [])
  -- The request sign-in makes for a caller.
  signIn <-
    raw "/v1/check" $
      object [consistent, "context" .= object ["values" .= object []], "object" .= policy, "subject" .= subject "person" "reader", "permission" .= ("can_access" :: Text)]
  parseEither (withObject "check" (\value -> value .: "decision" >>= withObject "decision" (.: "result"))) signIn @?= Right ("allowed" :: Text)
  forM_ ["enroller", "administrator", "team-administrator"] $ \who ->
    authority.check (person who) Auth.Enroll Auth.DeploymentPolicy >>= assertEqual (show who) (Right ())
  forM_ ["owner", "reader"] $ \who -> refused who Auth.Enroll Auth.DeploymentPolicy
  refused "enroller" Auth.Administer Auth.DeploymentPolicy
  refused "enroller" Auth.View fresh
  authority.enrollMembers [] >>= (@?= Right ())
  replicateM_ 2 $ authority.enrollMembers [newcomer] >>= (@?= Right ())
  authority.readMemberAccess [newcomer] >>= (@?= Right [direct])
  stored <-
    raw "/v1/relationships/query" $
      object
        [ consistent,
          "filter"
            .= object
              [ "objectType" .= ("publication_policy" :: Text),
                "objectId" .= ("hanmoto" :: Text),
                "relation" .= ("member" :: Text),
                "subjectType" .= ("person" :: Text),
                "subjectId" .= ("newcomer" :: Text)
              ]
        ]
  fmap (length . (.edges)) (parseEither (Data.Aeson.parseJSON @(Connection Value)) stored) @?= Right 1
  forM_ [Auth.Create, Auth.Administer] $ \permission -> refused "newcomer" permission Auth.DeploymentPolicy
  refused "newcomer" Auth.View fresh

exerciseCollections ::
  Auth.Authority ->
  Http.Manager ->
  (Bytes.ByteString -> Value -> Http.Request) ->
  IO ()
exerciseCollections authority manager post = do
  shelf <- KindID.genKindID @"col"
  page <- KindID.genKindID @"pub"
  let collection = Auth.ExistingCollection shelf
      publication = Auth.ExistingPublication page
      shelfRef = ref "collection" (KindID.toText shelf)
      pageRef = ref "publication" (KindID.toText page)
      policy = subject "publication_policy" "hanmoto"
      link = tuple pageRef "collection" (subject "collection" (KindID.toText shelf))
      team = object ["kind" .= ("set" :: Text), "objectType" .= ("team" :: Text), "objectId" .= ("shelvers" :: Text), "relation" .= ("member" :: Text)]
      raw path body = do
        reply <- Http.httpLbs (post path body) manager
        assertEqual (show (Http.responseBody reply)) status200 (Http.responseStatus reply)
        either assertFailure pure (eitherDecode @Value (Http.responseBody reply))
      write :: [Value] -> [Value] -> IO ()
      write puts deletes = do
        _ <- raw "/v1/relationships" (object ["tuples" .= puts, "deletes" .= deletes])
        pure ()
      decide target permissions cases =
        forM_ cases $ \(name, granted) -> forM_ permissions $ \permission -> do
          result <- authority.check (person name) permission target
          assertEqual (show (target, name, permission)) (if elem permission granted then Right () else Left Auth.Denied) result
      edit = [Auth.View, Auth.ViewHistory, Auth.Publish]
      manage = edit <> [Auth.Manage, Auth.ShareInternal, Auth.ShareExternal]
      own = manage <> [Auth.Erase, Auth.Own]
      administer = Auth.Erase : filter (/= Auth.Publish) manage
      contribute = [Auth.View, Auth.Contribute]
      manageShelf = contribute <> [Auth.Manage]
      administerShelf = manageShelf <> [Auth.Erase]
      ownShelf = administerShelf <> [Auth.Own]
      admin = person "administrator"
  write
    ( [tuple shelfRef role (subject "person" ("shelf-" <> role)) | role <- ["owner", "manager", "editor", "commenter", "viewer"]]
        <> [ tuple shelfRef "viewer" team,
             tuple shelfRef "policy" policy,
             tuple (ref "team" "shelvers") "member" (subject "person" "shelf-team-member"),
             tuple pageRef "owner" (subject "person" "page-owner"),
             tuple pageRef "policy" policy,
             link
           ]
    )
    []
  decide
    publication
    own
    [ ("shelf-viewer", [Auth.View]),
      ("shelf-commenter", [Auth.View]),
      ("shelf-team-member", [Auth.View]),
      ("shelf-editor", edit),
      ("shelf-manager", manage),
      ("shelf-owner", manage),
      ("administrator", administer),
      ("page-owner", own)
    ]
  decide
    collection
    ownShelf
    [ ("shelf-viewer", [Auth.View]),
      ("shelf-editor", contribute),
      ("shelf-manager", manageShelf),
      ("shelf-owner", ownShelf),
      ("administrator", administerShelf),
      ("page-owner", [])
    ]
  authority.holdsDirectly (person "shelf-manager") Auth.Manage page >>= (@?= Right True)
  authority.holdsDirectly admin Auth.Manage page >>= (@?= Right False)
  authority.holdsDirectlyOn (person "shelf-owner") Auth.Erase publication >>= (@?= Right False)
  forM_ [Auth.Manage, Auth.Contribute] $ \permission ->
    authority.holdsDirectlyOn admin permission collection >>= (@?= Right False)
  authority.checkMany (person "shelf-editor") [(Auth.View, publication), (Auth.Manage, publication), (Auth.Contribute, collection), (Auth.Manage, collection)]
    >>= (@?= Right [True, False, True, False])
  forM_ [("shelf-viewer", Auth.View), ("shelf-team-member", Auth.View), ("shelf-editor", Auth.Publish), ("shelf-manager", Auth.Manage)] $ \(name, permission) ->
    authority.lookup (person name) permission >>= assertEqual (show (name, permission)) (Right (Set.singleton page))
  let checkGranted who shelves publications = do
        authority.lookupCollections who Auth.ViewGranted >>= (@?= Right shelves)
        authority.lookup who Auth.ViewGranted >>= (@?= Right publications)
      onlyShelf = Set.singleton shelf
      onlyPage = Set.singleton page
      adminViewer = Auth.PersonSubject "administrator"
  forM_ ["shelf-viewer", "shelf-team-member"] $ \name ->
    checkGranted (person name) onlyShelf onlyPage
  checkGranted admin Set.empty Set.empty
  authority.changeCollectionRelations shelf "grant-admin-viewer" [Auth.PutRelation adminViewer Auth.Viewer] >>= (@?= Right ())
  checkGranted admin onlyShelf onlyPage
  authority.changeCollectionRelations shelf "revoke-admin-viewer" [Auth.RemoveRelation adminViewer Auth.Viewer] >>= (@?= Right ())
  checkGranted admin Set.empty Set.empty
  authority.lookupCollections admin Auth.View >>= (@?= Right onlyShelf)
  authority.lookup admin Auth.View >>= \result ->
    assertBool "administrator still sees the shelf page through policy" (fmap (Set.member page) result == Right True)
  authority.lookup (person "shelf-owner") Auth.Own >>= (@?= Right Set.empty)
  write [] [link]
  authority.check (person "shelf-viewer") Auth.View publication >>= (@?= Left Auth.Denied)
  authority.lookup (person "shelf-viewer") Auth.View >>= (@?= Right Set.empty)
  write [link] []

  bulk <- KindID.genKindID @"col"
  pages <- replicateM 1000 (KindID.genKindID @"pub")
  let seed [] = pure ()
      seed remaining = do
        let (batch, more) = splitAt 200 remaining
        write [tuple (ref "publication" (KindID.toText identifier)) "collection" (subject "collection" (KindID.toText bulk)) | identifier <- batch] []
        seed more
      readPage = withObject "lookup" $ \result -> do
        objects <- result .: "objects"
        state <- result .: "state" >>= withObject "state" (.: "status")
        pure (length (objects :: [Value]), state :: Text)
  write [tuple (ref "collection" (KindID.toText bulk)) "viewer" (subject "person" "bulk-reader")] []
  seed pages
  timed "one page of 1000" $ do
    result <-
      raw
        "/v1/lookup"
        ( object
            [ "objectType" .= ("publication" :: Text),
              "permission" .= ("can_view" :: Text),
              "subject" .= subject "person" "bulk-reader",
              "limit" .= (1000 :: Int),
              "cursor" .= Null,
              "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)],
              "context" .= object ["values" .= object []]
            ]
        )
    parseEither readPage result @?= Right (1000, "exhausted")
  timed "adapter pages of 100" $
    authority.lookup (person "bulk-reader") Auth.View >>= (@?= Right (Set.fromList pages))

  exerciseWrites authority shelf page bulk pages raw

exerciseWrites :: Auth.Authority -> CollectionId -> PublicationId -> CollectionId -> [PublicationId] -> (Bytes.ByteString -> Value -> IO Value) -> IO ()
exerciseWrites authority shelf page bulk pages raw = do
  second <- KindID.genKindID @"col"
  let change = authority.changeCollectionRelations second
      operator = Auth.AgentSubject "operator"
      agent = Auth.Principal operator (Auth.Agent Auth.Unowned) (Just "agent-session")
      resource = Auth.ExistingCollection second
      team = Auth.TeamMembers "shelvers"
      setup = [Auth.PutRelation (Auth.PersonSubject "second-owner") Auth.Owner, Auth.PutRelation operator Auth.Editor, Auth.PutRelation team Auth.Viewer, Auth.LinkPolicy]
      fetch request =
        authority.readCollectionRoles shelf Auth.Viewer request >>= \case
          Right (Right connection) -> pure connection
          failure -> assertFailure (show failure)
  replicateM_ 2 $ change "initialize" setup >>= (@?= Right ())
  authority.check (person "second-owner") Auth.Erase resource >>= (@?= Right ())
  authority.check agent Auth.Contribute resource >>= (@?= Right ())
  authority.check (person "shelf-team-member") Auth.View resource >>= (@?= Right ())
  authority.check (person "administrator") Auth.Manage resource >>= (@?= Right ())
  replicateM_ 2 $ change "remove" [Auth.RemoveRelation operator Auth.Editor] >>= (@?= Right ())
  change "invalid-owner" [Auth.PutRelation operator Auth.Owner] >>= (@?= Left Auth.AuthorityUnavailable)
  change "invalid-link" [Auth.PutRelation operator Auth.Viewer, Auth.JoinCollection shelf] >>= (@?= Left Auth.AuthorityUnavailable)
  authority.check agent Auth.View resource >>= (@?= Left Auth.Denied)
  replicateM_ 2 $ authority.changeRelations page "move" [Auth.LeaveCollection shelf, Auth.JoinCollection second] >>= (@?= Right ())
  let publication = Auth.ExistingPublication page
  authority.check (person "shelf-viewer") Auth.View publication >>= (@?= Left Auth.Denied)
  authority.check (person "shelf-team-member") Auth.View publication >>= (@?= Right ())
  authority.changeRelations page "absent" [Auth.LeaveCollection shelf] >>= (@?= Right ())
  result <-
    raw "/v1/relationships/query" $
      object
        [ "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)],
          "filter" .= object ["objectType" .= ("publication" :: Text), "objectId" .= KindID.toText page, "relation" .= ("collection" :: Text)]
        ]
  fmap (length . (.edges)) (parseEither (Data.Aeson.parseJSON @(Connection Value)) result) @?= Right 1
  authority.lookupCollections (person "shelf-viewer") Auth.View >>= (@?= Right (Set.singleton shelf))
  authority.lookupCollections (person "second-owner") Auth.Own >>= (@?= Right (Set.singleton second))
  authority.lookupCollections (person "administrator") Auth.View >>= (@?= Right (Set.fromList [shelf, second]))
  ordered <- map (.node) . (.edges) <$> fetch (PageRequest 100 Forward Nothing)
  sort ordered @?= sort [Auth.PersonSubject "shelf-viewer", team]
  forM_ [1, 7, 20] $ \size -> do
    report <- checkConformance (defaultConformanceConfig size) id fetch ordered
    assertBool (Text.unpack (renderConformanceReport report)) (conformancePassed report)
  released <- replicateM 10 $ do
    ids <- authority.releaseCollectionMembers bulk >>= either (assertFailure . show) pure
    length ids @?= 100
    pure ids
  sort (concat released) @?= sort pages
  authority.releaseCollectionMembers bulk >>= (@?= Right [])
  authority.lookup (person "bulk-reader") Auth.View >>= (@?= Right Set.empty)
  replicateM_ 2 $ authority.clearCollection shelf >>= (@?= Right ())
  authority.check (person "shelf-owner") Auth.View (Auth.ExistingCollection shelf) >>= (@?= Left Auth.Denied)
  authority.readCollectionRoles shelf Auth.Owner (PageRequest 100 Forward Nothing) >>= \case
    Right (Right connection) -> connection.edges @?= []
    failure -> assertFailure (show failure)

exercisePreviousSchema :: String -> String -> IO ()
exercisePreviousSchema url key = do
  base <- Http.parseRequest url
  manager <- Http.newManager Http.defaultManagerSettings
  p <- KindID.genKindID @"pub"
  c <- KindID.genKindID @"col"
  let endpoint = base {Http.requestHeaders = [("Authorization", "Bearer " <> Bytes.pack key)]}
      authority = bindEn manager endpoint Auth.unavailableAuthority
      owner = person "owner"
      publish = [Auth.PutRelation owner.subject Auth.Owner, Auth.LinkPolicy]
      publication = Auth.ExistingPublication p
      collection = Auth.ExistingCollection c
  authority.check owner Auth.View collection >>= (@?= Left Auth.AuthorityUnavailable)
  authority.changeCollectionRelations c "create" publish >>= (@?= Left Auth.AuthorityUnavailable)
  authority.changeRelations p "join" (publish <> [Auth.JoinCollection c]) >>= (@?= Left Auth.AuthorityUnavailable)
  authority.check owner Auth.View publication >>= (@?= Left Auth.Denied)
  authority.lookupCollections owner Auth.View >>= (@?= Left Auth.AuthorityUnavailable)
  authority.changeRelations p "publish" publish >>= (@?= Right ())
  authority.check owner Auth.View publication >>= (@?= Right ())
  authority.checkMany owner [(Auth.View, publication), (Auth.View, collection)] >>= (@?= Right [True, False])
  authority.readCollectionRoles c Auth.Owner (PageRequest 100 Forward Nothing) >>= \case
    Right (Right connection) -> connection.edges @?= []
    failure -> assertFailure (show failure)
  authority.releaseCollectionMembers c >>= (@?= Right [])
  authority.clearCollection c >>= (@?= Right ())

timed :: String -> IO () -> IO ()
timed label action = do
  before <- getMonotonicTimeNSec
  action
  after <- getMonotonicTimeNSec
  let elapsed = div (after - before) 1_000_000
  hPutStrLn stderr ("collection lookup, " <> label <> ": " <> show elapsed <> " ms, exhausted")
  assertBool label (elapsed < 3000)
