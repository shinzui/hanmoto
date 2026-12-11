module EnAcceptance (exerciseEn) where

import Control.Monad (forM_, replicateM)
import Data.Aeson (Value, eitherDecode, encode, object, withObject, (.:), (.=))
import Data.Aeson.Types (parseEither)
import Data.ByteString.Char8 qualified as Bytes
import Data.KindID qualified as KindID
import Data.List (sort)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.En (bindEn)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (status200)
import Relay.Pagination (Connection (..), Direction (..), Edge (..), PageRequest (..))
import Relay.Pagination.Conformance (checkConformance, conformancePassed, defaultConformanceConfig, renderConformanceReport)
import Test.Tasty.HUnit (assertBool, assertFailure, (@?=))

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
      user person = Auth.Principal person Auth.Person Nothing
      agent = Auth.Principal operator (Auth.Agent (Auth.OwnedBy owner)) (Just "session")
      resource = Auth.ExistingPublication publication
      create = Auth.NewPublication publication
      ownerWrites = [Auth.PutRelation owner Auth.Owner, Auth.PutRelation operator Auth.Editor, Auth.LinkPolicy]
      transfer = [Auth.RemoveRelation owner Auth.Owner, Auth.PutRelation reader Auth.Owner]
      ref :: Text -> Text -> Value
      ref kind identifier = object ["objectType" .= kind, "objectId" .= identifier]
      subject :: Text -> Text -> Value
      subject kind identifier = object ["kind" .= ("id" :: Text), "objectType" .= kind, "objectId" .= identifier]
      tuple :: Value -> Text -> Value -> Value
      tuple target relation principal = object ["object" .= target, "relation" .= relation, "subject" .= principal]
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
  authority.check (user owner) Auth.Erase resource >>= (@?= Right ())
  authority.check agent Auth.Publish resource >>= (@?= Right ())
  authority.check agent Auth.Erase resource >>= (@?= Left Auth.Denied)
  authority.check (user reader) Auth.View resource >>= (@?= Left Auth.Denied)
  authority.changeRelations publication "team" [Auth.PutRelation (Auth.TeamMembers "readers") Auth.Viewer] >>= (@?= Right ())
  authority.check (user reader) Auth.View resource >>= (@?= Right ())
  authority.check (user reader) Auth.ViewHistory resource >>= (@?= Left Auth.Denied)
  authority.lookup (user reader) Auth.View >>= (@?= Right (Set.fromList (publication : otherPublications)))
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
