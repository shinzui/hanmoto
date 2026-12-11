-- | Hanmoto's optional Meibo owner directory against a fake Meibo, Shōmei token
-- endpoint and En.
module Main (main) where

import Data.Aeson (Value, encode, object, (.=))
import Data.Aeson.Types (parseEither)
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.Map.Strict qualified as Map
import Data.Maybe (isNothing)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8)
import Hanmoto.Server.Authority (AgentOwner (..), Authority (..), AuthorityFailure (..), Principal (..), PrincipalKind (..), Subject (..))
import Hanmoto.Server.En (bindStandaloneEn, teamMemberPage)
import Hanmoto.Server.Meibo
import Hanmoto.Server.Shomei (Session (..))
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (Status, status200, status403, status404, status500)
import Network.Wai qualified as Wai
import Network.Wai.Handler.Warp qualified as Warp
import Test.Tasty (TestTree, defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertEqual, testCase)

organization, agentUser, agentId, datastore :: Text
organization = "org_pilot"
agentUser = "user_01agent"
agentId = "agent_01pilot"
datastore = "ds_labs"

-- | The fake directory: path (with query) to a status and body.
type Routes = IORef (Map.Map Text (Status, Value))

ownerView :: Integer -> Text -> Value -> Value
ownerView revision lifecycle ownership =
  object
    [ "organization_id" .= organization,
      "agent_id" .= agentId,
      "agent_lifecycle" .= lifecycle,
      "ownership" .= ownership,
      "directory_revision" .= revision,
      "datastore_id" .= datastore,
      "observed_at" .= ("2026-12-06T00:00:00Z" :: Text)
    ]

assigned :: Text -> Text -> Text -> Bool -> Value
assigned principal kind lifecycle member =
  object
    [ "state" .= ("assigned" :: Text),
      "assigned_at" .= ("2026-12-06T00:00:00Z" :: Text),
      "owner" .= object ["principal_id" .= principal, "kind" .= kind, "lifecycle" .= lifecycle, "organization_member" .= member]
    ]

principalView :: Text -> Text -> Text -> Value
principalView principal kind lifecycle = object ["principal_id" .= principal, "kind" .= kind, "lifecycle" .= lifecycle, "handle" .= principal]

ownerPath :: Text
ownerPath = "/v1/organizations/" <> organization <> "/agents/" <> agentId <> "/owner"

baseRoutes :: Value -> Map.Map Text (Status, Value)
baseRoutes owner =
  Map.fromList
    [ ("/v1/principals/by-credential/" <> agentUser, (status200, principalView agentId "agent" "active")),
      (ownerPath, (status200, owner)),
      ("/v1/principals/person_01owner/credential", (status200, object ["principal_id" .= ("person_01owner" :: Text), "shomei_sub" .= ("user_01owner" :: Text), "linked_at" .= ("2026-12-06T00:00:00Z" :: Text)]))
    ]

fakeMeibo :: Routes -> IORef Int -> Wai.Application
fakeMeibo routes tokens request respond
  | Wai.rawPathInfo request == "/oauth/token" = do
      atomicModifyIORef' tokens (\n -> (n + 1, ()))
      respond (json status200 (object ["access_token" .= ("service-token" :: Text), "expires_in" .= (3600 :: Int), "token_type" .= ("Bearer" :: Text)]))
  | lookup "Authorization" (Wai.requestHeaders request) /= Just "Bearer service-token" = respond (json status403 (object []))
  | otherwise = do
      table <- readIORef routes
      let key = decodeUtf8 (Wai.rawPathInfo request <> Wai.rawQueryString request)
      respond (maybe (json status404 (object ["code" .= ("not_found" :: Text)])) (uncurry json) (Map.lookup key table))
  where
    json status value = Wai.responseLBS status [("Content-Type", "application/json")] (encode value)

withDirectory :: (Routes -> IORef Int -> MeiboOwners -> IO a) -> IO a
withDirectory = withScope (OnlyAgents (Set.singleton agentUser))

-- | A fake Meibo; the counter counts service tokens, so 0 means Meibo was never called.
withScope :: AgentScope -> (Routes -> IORef Int -> MeiboOwners -> IO a) -> IO a
withScope scope action = do
  routes <- newIORef Map.empty
  tokens <- newIORef 0
  Warp.testWithApplication (pure (fakeMeibo routes tokens)) $ \port -> do
    manager <- Http.newManager Http.defaultManagerSettings
    let origin = "http://127.0.0.1:" <> Text.pack (show port)
    owners <- newMeiboOwners manager (MeiboConfig origin origin "hanmoto-meibo" "secret" organization datastore scope)
    action routes tokens owners

resolveWith :: MeiboOwners -> Text -> IO (Either AuthorityFailure MeiboOwner)
resolveWith owners agent = maybe (fail "expected an agent in scope") id (meiboOwnerFor owners agent)

-- | The En owner a deployment records by hand with @responsible_person@.
enOwner :: Text
enOwner = "user_01h455vb4pex5vsknk084sn02q"

-- | A fake En that admits every subject and names 'enOwner' as every agent's owner.
fakeEn :: Wai.Application
fakeEn request respond = do
  _ <- Wai.strictRequestBody request
  respond . Wai.responseLBS status200 [("Content-Type", "application/json")] . encode $ case Wai.rawPathInfo request of
    "/v1/lookup-subjects" ->
      object
        [ "subjects" .= [object ["decision" .= allowed, "subject" .= object ["objectType" .= ("person" :: Text), "objectId" .= enOwner]]],
          "state" .= object ["status" .= ("exhausted" :: Text)]
        ]
    "/v1/relationships" -> object ["token" .= ("t" :: Text)]
    _ -> object ["decision" .= allowed]
  where
    allowed = object ["result" .= ("allowed" :: Text)]

-- | The agent owner Hanmoto's standalone authority settles on for 'agentUser'.
authenticatedOwner :: Maybe MeiboOwners -> IO (Either AuthorityFailure PrincipalKind)
authenticatedOwner meibo =
  Warp.testWithApplication (pure fakeEn) $ \port -> do
    manager <- Http.newManager Http.defaultManagerSettings
    en <- Http.parseRequest ("http://127.0.0.1:" <> show port)
    let verify _ = pure (Right (AgentSession agentUser "sid" Nothing))
        authority = bindStandaloneEn manager en verify (\_ _ _ -> pure (Right ())) meibo
    fmap (.kind) <$> authority.authenticate "token"

main :: IO ()
main = defaultMain (testGroup "Meibo owners" [decisions, overHttp, mirror, agentOwnership])

-- | Meibo is optional: off, or for agents outside its scope, owners come from En
-- without a Meibo call. In scope, an unreachable Meibo leaves the owner
-- unavailable instead of failing the agent's request.
agentOwnership :: TestTree
agentOwnership =
  testGroup
    "agent ownership"
    [ testCase "with Meibo off, the owner comes from En" $
        withDirectory $ \_ tokens _ -> do
          authenticatedOwner Nothing >>= assertEqual "" (Right (Agent (OwnedBy (PersonSubject enOwner))))
          readIORef tokens >>= assertEqual "Meibo never called" 0,
      testCase "an agent outside a listed scope keeps the En owner" $
        withScope (OnlyAgents (Set.singleton "user_other")) $ \_ tokens owners -> do
          authenticatedOwner (Just owners) >>= assertEqual "" (Right (Agent (OwnedBy (PersonSubject enOwner))))
          readIORef tokens >>= assertEqual "Meibo never called" 0,
      testCase "all agents mode takes an unlisted agent's owner from Meibo" $
        withScope AllAgents $ \routes _ owners -> do
          writeIORef routes (baseRoutes (ownerView 7 "active" (assigned "person_01owner" "person" "active" True)))
          authenticatedOwner (Just owners) >>= assertEqual "" (Right (Agent (OwnedBy (PersonSubject "user_01owner")))),
      testCase "a refused owner leaves the agent unowned, without En" $
        withScope AllAgents $ \routes _ owners -> do
          writeIORef routes (baseRoutes (ownerView 7 "active" (assigned "person_01owner" "person" "paused" True)))
          authenticatedOwner (Just owners) >>= assertEqual "" (Right (Agent Unowned)),
      testCase "an unreachable Meibo leaves the owner unavailable and the agent authenticated" $
        withScope AllAgents $ \routes _ owners -> do
          writeIORef routes (Map.insert ownerPath (status500, object []) (baseRoutes (object [])))
          authenticatedOwner (Just owners) >>= assertEqual "" (Right (Agent OwnerUnavailable))
    ]

-- | The mirror reads Hanmoto's current team members from En's relationship query.
mirror :: TestTree
mirror =
  testCase "a page of mirrored team members decodes to their subjects" $
    assertEqual
      ""
      (Right ([PersonSubject "user_a", AgentSubject "agent:user_b"], Just "next"))
      ( parseEither
          teamMemberPage
          ( object
              [ "edges" .= [edge (subject "person" "user_a"), edge (subject "agent" "agent:user_b")],
                "pageInfo" .= object ["hasNextPage" .= True, "hasPreviousPage" .= False, "endCursor" .= ("next" :: Text)]
              ]
          )
      )
  where
    subject kind identifier = object ["kind" .= ("id" :: Text), "objectType" .= (kind :: Text), "objectId" .= (identifier :: Text)]
    edge member =
      object
        [ "cursor" .= ("c" :: Text),
          "node"
            .= object
              [ "object" .= object ["objectType" .= ("team" :: Text), "objectId" .= ("team:meibo-team_01eng" :: Text)],
                "relation" .= ("member" :: Text),
                "subject" .= member
              ]
        ]

decisions :: TestTree
decisions =
  testGroup
    "decisions"
    [ testCase "an active member person owner is accepted" $
        assertEqual "" (Right (OwnerPerson "p")) (ownerDecision expected (answer 5 "active" (Just ("p", "person", "active", True)))),
      testCase "a team owner is accepted" $
        assertEqual "" (Right (OwnerTeam "t")) (ownerDecision expected (answer 5 "active" (Just ("t", "team", "active", True)))),
      testCase "a paused owner, a non-member owner and an unassigned agent are refused" $ do
        assertBool "paused" (isLeft (ownerDecision expected (answer 5 "active" (Just ("p", "person", "paused", True)))))
        assertBool "non-member" (isLeft (ownerDecision expected (answer 5 "active" (Just ("p", "person", "active", False)))))
        assertBool "unassigned" (isLeft (ownerDecision expected (answer 5 "active" Nothing))),
      testCase "a paused agent is refused" $
        assertBool "" (isLeft (ownerDecision expected (answer 5 "paused" (Just ("p", "person", "active", True))))),
      testCase "another datastore and an older revision are refused" $ do
        assertBool "datastore" (isLeft (ownerDecision (Expectation "o" "a" "other" 0) (answer 5 "active" (Just ("p", "person", "active", True)))))
        assertBool "revision" (isLeft (ownerDecision (Expectation "o" "a" "d" 6) (answer 5 "active" (Just ("p", "person", "active", True))))),
      testCase "a roster keeps active, linked people and agents" $
        assertEqual
          ""
          (Set.fromList [PersonSubject "user_a", AgentSubject "agent:user_b"])
          ( rosterSubjects
              [ (RosterMember "person_a" "person" "active", Just "user_a"),
                (RosterMember "agent_b" "agent" "active", Just "user_b"),
                (RosterMember "person_c" "person" "paused", Just "user_c"),
                (RosterMember "person_d" "person" "active", Nothing),
                (RosterMember "service_e" "service" "active", Just "user_e"),
                (RosterMember "team_f" "team" "active", Nothing)
              ]
          )
    ]
  where
    expected = Expectation "o" "a" "d" 0
    answer revision lifecycle owner = OwnerRead "o" "a" lifecycle "d" revision owner
    isLeft = either (const True) (const False)

overHttp :: TestTree
overHttp =
  testGroup
    "over HTTP"
    [ testCase "an agent outside the listed scope keeps the En path" $
        withDirectory $
          \_ _ owners -> assertBool "" (isNothing (meiboOwnerFor owners "user_other")),
      testCase "a person owner maps to its Shōmei user id" $
        withDirectory $ \routes tokens owners -> do
          writeIORef routes (baseRoutes (ownerView 7 "active" (assigned "person_01owner" "person" "active" True)))
          first <- resolveWith owners agentUser
          assertEqual "" (Right (MeiboPerson (PersonSubject "user_01owner"))) first
          _ <- resolveWith owners agentUser
          readIORef tokens >>= assertEqual "token reused" 1,
      testCase "a team owner maps to its mirrored team" $
        withDirectory $ \routes _ owners -> do
          writeIORef routes (baseRoutes (ownerView 7 "active" (assigned "team_01eng" "team" "active" True)))
          resolveWith owners agentUser >>= assertEqual "" (Right (MeiboTeam "team_01eng" (TeamMembers "team:meibo-team_01eng")))
          assertEqual "" (Just "team_01eng") (teamIdOf "team:meibo-team_01eng"),
      testCase "a paused owner leaves the agent without an owner" $
        withDirectory $ \routes _ owners -> do
          writeIORef routes (baseRoutes (ownerView 7 "active" (assigned "person_01owner" "person" "paused" True)))
          resolveWith owners agentUser >>= assertBool "" . refused,
      testCase "an owner with no Shōmei link is refused" $
        withDirectory $ \routes _ owners -> do
          writeIORef routes (Map.delete "/v1/principals/person_01owner/credential" (baseRoutes (ownerView 7 "active" (assigned "person_01owner" "person" "active" True))))
          resolveWith owners agentUser >>= assertBool "" . refused,
      testCase "an owner read Meibo refuses is a refusal" $
        withDirectory $ \routes _ owners -> do
          writeIORef routes (Map.insert ownerPath (status403, object ["code" .= ("not_organization_member" :: Text)]) (baseRoutes (object [])))
          resolveWith owners agentUser >>= assertBool "" . refused,
      testCase "an unreadable owner makes the authority unavailable" $
        withDirectory $ \routes _ owners -> do
          writeIORef routes (Map.insert ownerPath (status500, object []) (baseRoutes (object [])))
          resolveWith owners agentUser >>= assertEqual "" (Left AuthorityUnavailable),
      testCase "a read older than one already accepted is refused" $
        withDirectory $ \routes _ owners -> do
          writeIORef routes (baseRoutes (ownerView 9 "active" (assigned "person_01owner" "person" "active" True)))
          resolveWith owners agentUser >>= assertEqual "newer" (Right (MeiboPerson (PersonSubject "user_01owner")))
          writeIORef routes (baseRoutes (ownerView 8 "active" (assigned "person_01owner" "person" "active" True)))
          resolveWith owners agentUser >>= assertBool "older" . refused,
      testCase "a team roster pages through Meibo's flattened members" $
        withDirectory $ \routes _ owners -> do
          let page :: [Value] -> Maybe Text -> Value
              page members next =
                object
                  [ "edges" .= [object ["node" .= member, "cursor" .= ("c" :: Text)] | member <- members],
                    "pageInfo" .= object ["hasNextPage" .= maybe False (const True) next, "hasPreviousPage" .= False, "endCursor" .= next]
                  ]
              link :: Text -> Text -> (Text, (Status, Value))
              link principal user = ("/v1/principals/" <> principal <> "/credential", (status200, object ["principal_id" .= principal, "shomei_sub" .= user, "linked_at" .= ("2026-12-06T00:00:00Z" :: Text)]))
          writeIORef routes $
            Map.fromList
              [ ("/v1/teams/team_01eng/members?expand=true&first=100", (status200, page [principalView "person_a" "person" "active", principalView "team_01sub" "team" "active"] (Just "next"))),
                ("/v1/teams/team_01eng/members?expand=true&first=100&cursor=next", (status200, page [principalView "agent_b" "agent" "active", principalView "person_c" "person" "paused", principalView "service_d" "service" "active"] Nothing)),
                link "person_a" "user_a",
                link "agent_b" "user_b",
                link "person_c" "user_c"
              ]
          teamRoster owners "team_01eng" >>= assertEqual "" (Right (Set.fromList [PersonSubject "user_a", AgentSubject "agent:user_b"]))
    ]
  where
    refused = \case
      Right (MeiboRefused _) -> True
      _ -> False
