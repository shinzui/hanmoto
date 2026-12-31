module Hanmoto.Server.En (bindEn, bindStandaloneEn, reconcileMeiboTeams, teamMemberPage) where

import Control.Concurrent (threadDelay)
import Control.Exception (SomeException, try)
import Control.Monad (forM_, forever, unless, when)
import Control.Monad.Except (ExceptT (..), catchError, runExceptT, throwError)
import Data.Aeson (FromJSON (..), Value, encode, object, withObject, (.:), (.:?), (.=))
import Data.Aeson.Types (Pair, Parser, parseEither)
import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as Bytes
import Data.KindID qualified as KindID
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Server.Authority
import Hanmoto.Server.Meibo (MeiboOwner (..), MeiboOwners, knownTeams, meiboOwnerFor, rememberTeam, teamIdOf, teamRoster, teamSubject)
import Hanmoto.Server.ProviderHttp (postProvider, queryProvider)
import Hanmoto.Server.Shomei (Session (..))
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (renderQuery)
import Relay.Pagination (Connection, Direction (..), PageRequest (..), cursorToText)
import Relay.Pagination.Servant (RelayPageError)
import System.IO (hFlush, hPutStrLn, stderr)

-- The configured request targets a private En v1 endpoint. A caller's
-- Shomei credential never travels to En. Identity and subject resolution
-- are supplied by the surrounding deployment's Authority.
bindEn :: Http.Manager -> Http.Request -> Authority -> Authority
bindEn manager endpoint authority =
  authority
    { check = \principal permission resource -> runExceptT $ do
        allowed <- post "/v1/check" (common principal permission <> ["object" .= resourceRef resource]) checkResponse
        unless allowed (throwError Denied),
      checkMany = \principal pairs ->
        runExceptT $
          post "/v1/batch-check" (fullyConsistent <> ["pairs" .= map (batchPair principal) pairs]) (batchResponse (length pairs)),
      lookup = search "publication" (KindID.parseText @"pub"),
      lookupCollections = search "collection" (KindID.parseText @"col"),
      changeRelations = \publication _ changes ->
        runExceptT $
          writeChanges (resourceRef (ExistingPublication publication)) changes,
      changeCollectionRelations = \collection _ changes -> runExceptT $ do
        when (any membership changes) (throwError AuthorityUnavailable)
        writeChanges (resourceRef (ExistingCollection collection)) changes,
      readCollectionRoles = \collection relation ->
        relationshipPage manager endpoint "collection" (KindID.toText collection) (relationName relation) (readSubject "member"),
      releaseCollectionMembers = runExceptT . release,
      clearCollection = \collection -> runExceptT $
        post "/v1/relationships/delete-by-filter" ["filter" .= resourceRef (ExistingCollection collection), "dryRun" .= False] $
          withObject "En delete" $ \reply -> do
            _ <- reply .: "count" :: Parser Int
            pure (),
      holdsDirectlyOn = holdsOn,
      holdsDirectly = \principal permission publication -> holdsOn principal permission (ExistingPublication publication),
      readAdministrators =
        relationshipPage manager endpoint "publication_policy" "hanmoto" "administrator" $ \value -> do
          subject <- readSubject "administrator_member" value
          case subject of
            AgentSubject _ -> fail "Unexpected administrator subject"
            _ -> pure subject,
      readRoles = \publication relation ->
        relationshipPage manager endpoint "publication" (KindID.toText publication) (relationName relation) (readSubject "member"),
      linkPolicies = \publications ->
        runExceptT (mapM_ (\batch -> writeTuples (map (policyTuple . resourceRef . ExistingPublication) batch) []) (policyBatches publications)),
      checkShare = \publication share -> runExceptT $ do
        allowed <-
          post
            "/v1/check"
            ( fullyConsistent
                <> [ "object" .= objectRef "publication" (KindID.toText publication),
                     "subject" .= concrete "share_link" (KindID.toText share),
                     "permission" .= ("can_redeem" :: Text)
                   ]
            )
            checkResponse
        unless allowed (throwError Denied),
      changeShare = \publication share present -> runExceptT $ do
        let relation =
              object
                [ "object" .= objectRef "publication" (KindID.toText publication),
                  "subject" .= concrete "share_link" (KindID.toText share),
                  "relation" .= ("guest" :: Text)
                ]
        if present then writeTuples [relation] [] else writeTuples [] [relation],
      readMemberAccess = \case
        [] -> pure (Right [])
        subjects -> runExceptT $ do
          let bases = ["can_access", "direct_access", "team_access"]
              pairs = [object ["subject" .= subjectWire subject, "permission" .= basis, "object" .= policyRef] | subject <- subjects, basis <- bases :: [Text]]
          decisions <- post "/v1/batch-check" (fullyConsistent <> ["pairs" .= pairs]) (batchResponse (length pairs))
          pure (memberAccesses decisions),
      enrollMembers = \case
        [] -> pure (Right ())
        subjects ->
          runExceptT $
            writeTuples [object ["object" .= policyRef, "relation" .= ("member" :: Text), "subject" .= subjectWire subject] | subject <- subjects] []
    }
  where
    post :: ByteString -> [Pair] -> (Value -> Parser a) -> ExceptT AuthorityFailure IO a
    post route fields decode = enPost manager endpoint route fields decode
    writeTuples :: [Value] -> [Value] -> ExceptT AuthorityFailure IO ()
    writeTuples puts deletes = post "/v1/relationships" ["tuples" .= puts, "deletes" .= deletes] writeResponse

    memberAccesses (access : direct : viaTeam : more) = MemberAccess {access, direct, viaTeam} : memberAccesses more
    memberAccesses _ = []

    membership = \case
      JoinCollection _ -> True
      LeaveCollection _ -> True
      _ -> False

    writeChanges target changes =
      writeTuples
        ( [tuple target subject relation | PutRelation subject relation <- changes]
            <> [policyTuple target | LinkPolicy <- changes]
            <> [memberLink target collection | JoinCollection collection <- changes]
        )
        ( [tuple target subject relation | RemoveRelation subject relation <- changes]
            <> [memberLink target collection | LeaveCollection collection <- changes]
        )

    memberLink target collection =
      object ["object" .= target, "relation" .= ("collection" :: Text), "subject" .= concrete "collection" (KindID.toText collection)]

    -- Start at the first remaining page on each retry. Even links to malformed
    -- publication IDs must be retired before an empty result signals completion.
    release collection = do
      let scope =
            object
              [ "objectType" .= ("publication" :: Text),
                "relation" .= ("collection" :: Text),
                "subjectType" .= ("collection" :: Text),
                "subjectId" .= KindID.toText collection
              ]
          payload = object ["filter" .= scope, "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)]]
          readId = withObject "En link" $ \node -> node .: "object" >>= withObject "publication" (.: "objectId")
      reply <- ExceptT $ queryProvider manager endpoint "/v1/relationships/query" "?first=100" (Http.RequestBodyLBS (encode payload))
      page <- either (const (throwError AuthorityUnavailable)) pure reply
      (ids, _) <- either (const (throwError AuthorityUnavailable)) pure (parseEither (memberPage readId) page)
      if null ids
        then pure []
        else do
          writeTuples [] [memberLink (objectRef "publication" identifier) collection | identifier <- ids]
          case [pub | Right pub <- map (KindID.parseText @"pub") ids] of
            [] -> release collection
            valid -> pure valid

    search kind parse principal permission = runExceptT (pages Set.empty Set.empty Nothing)
      where
        pages seen accumulated cursor = do
          (identifiers, next) <-
            post "/v1/lookup" (common principal permission <> ["objectType" .= kind, "limit" .= (100 :: Int), "cursor" .= cursor]) (lookupResponse kind parse)
          let results = Set.union accumulated identifiers
          case next of
            Nothing -> pure results
            Just value
              | Set.member value seen -> throwError AuthorityUnavailable
              | otherwise -> pages (Set.insert value seen) results (Just value)

    holdsOn principal permission resource = runExceptT $ case resource of
      ExistingPublication _ -> directCheck
      ExistingCollection _ -> directCheck
      _ -> pure True
      where
        directCheck = case directPermission permission of
          Nothing -> pure True
          Just direct -> post "/v1/check" (fullyConsistent <> directFields principal resource direct) checkResponse

    directFields principal resource direct =
      [ "subject" .= subjectWire principal.subject,
        "permission" .= direct,
        "object" .= resourceRef resource
      ]

    policyBatches [] = []
    policyBatches publications =
      let (batch, remaining) = splitAt 100 publications
       in batch : policyBatches remaining

    common principal permission =
      [ "subject" .= subjectWire principal.subject,
        "permission" .= permissionName permission
      ]
        <> fullyConsistent

-- Standalone deployments provision Shomei users and service backing users
-- explicitly in En. Delegated tokens use the agent's authority. When the
-- optional Meibo integration is configured, an agent in its scope takes its
-- accountable owner from Meibo instead of En.
bindStandaloneEn ::
  Http.Manager ->
  Http.Request ->
  (Text -> IO (Either AuthorityFailure Session)) ->
  (Text -> Text -> Text -> IO (Either AuthorityFailure ())) ->
  Maybe MeiboOwners ->
  Authority
bindStandaloneEn manager endpoint verify recordDelegation meibo =
  bindEn manager endpoint $
    unavailableAuthority
      { authenticate = \token -> runExceptT $ do
          session <- ExceptT (verify token)
          case session of
            MemberSession user -> do
              let person = PersonSubject user
              requireMember person
              pure (Principal person Person Nothing)
            AgentSession agent sid represented -> do
              let subject = AgentSubject ("agent:" <> agent)
              requireMember subject
              forM_ represented (requireMember . PersonSubject)
              owner <- case meibo >>= (`meiboOwnerFor` agent) of
                Nothing -> maybe Unowned OwnedBy <$> accountableOwner subject
                Just fromMeibo -> meiboOwner fromMeibo
              forM_ represented (\user -> ExceptT (recordDelegation sid agent user))
              pure (Principal subject (Agent owner) (Just sid)),
        verifyProof = \_ _ _ -> pure (Left InvalidCredentials),
        resolveSubject = \eligibility identifier -> runExceptT $ do
          subject <- maybe (throwError Denied) pure (parseSubject identifier)
          case eligibility of
            ActiveOnly -> requireMember subject
            AnyLifecycle -> pure ()
          pure subject
      }
  where
    requireMember subject = do
      let candidate = case subject of
            TeamMembers team -> concrete "team" team
            _ -> subjectWire subject
      allowed <-
        enPost
          manager
          endpoint
          "/v1/check"
          (fullyConsistent <> ["subject" .= candidate, "permission" .= ("can_access" :: Text), "object" .= objectRef "publication_policy" "hanmoto"])
          checkResponse
      unless allowed (throwError Denied)
    accountableOwner (AgentSubject agent) = do
      owner <-
        enPost
          manager
          endpoint
          "/v1/lookup-subjects"
          ( fullyConsistent
              <> [ "object" .= objectRef "agent" agent,
                   "permission" .= ("accountable_owner" :: Text),
                   "subjectType" .= ("person" :: Text),
                   "limit" .= (2 :: Int)
                 ]
          )
          ownerResponse
      case owner of
        Nothing -> pure Nothing
        Just person ->
          (requireMember person >> pure (Just person)) `catchError` \case
            Denied -> pure Nothing
            failure -> throwError failure
    accountableOwner _ = pure Nothing
    -- Meibo has already required an active owner with explicit organization
    -- membership; Hanmoto still requires that the owner may use Hanmoto. Only
    -- creating a publication needs the owner, so an unreachable Meibo leaves
    -- the owner unavailable instead of failing the agent's request.
    meiboOwner fromMeibo =
      ( do
          decided <- ExceptT fromMeibo
          maybe Unowned OwnedBy <$> case decided of
            MeiboRefused _ -> pure Nothing
            MeiboPerson person -> usable person
            MeiboTeam team subject -> do
              forM_ meibo $ \owners -> ExceptT (fmap (const ()) <$> syncMeiboTeam manager endpoint owners team)
              usable subject
      )
        `catchError` \case
          AuthorityUnavailable -> pure OwnerUnavailable
          failure -> throwError failure
    usable subject =
      (requireMember subject >> pure (Just subject)) `catchError` \case
        Denied -> pure Nothing
        failure -> throwError failure

-- | Make Hanmoto's mirrored team hold exactly the Meibo team's current members.
syncMeiboTeam :: Http.Manager -> Http.Request -> MeiboOwners -> Text -> IO (Either AuthorityFailure (Int, Int))
syncMeiboTeam manager endpoint owners team = runExceptT $ do
  wanted <- ExceptT (teamRoster owners team)
  ExceptT (Right <$> rememberTeam owners team)
  let teamObject = case teamSubject team of
        TeamMembers identifier -> identifier
        _ -> team
  present <- Set.fromList <$> allMembers teamObject Nothing []
  let member subject = object ["object" .= objectRef "team" teamObject, "subject" .= subjectWire subject, "relation" .= ("member" :: Text)]
      puts = map member (Set.toList (Set.difference wanted present))
      deletes = map member (Set.toList (Set.difference present wanted))
  unless (null puts && null deletes) $
    enPost manager endpoint "/v1/relationships" ["tuples" .= puts, "deletes" .= deletes] writeResponse
  pure (length puts, length deletes)
  where
    allMembers teamObject cursor acc = do
      reply <-
        ExceptT $
          queryProvider
            manager
            endpoint
            "/v1/relationships/query"
            (renderQuery True (("first", Just "100") : [("after", Just (encodeUtf8 value)) | Just value <- [cursor]]))
            ( Http.RequestBodyLBS
                ( encode
                    ( object
                        [ "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)],
                          "filter" .= object ["objectType" .= ("team" :: Text), "objectId" .= teamObject, "relation" .= ("member" :: Text)]
                        ]
                    )
                )
            )
      page <- either (const (throwError AuthorityUnavailable)) pure reply
      (subjects, next) <- either (const (throwError AuthorityUnavailable)) pure (parseEither teamMemberPage page)
      case next of
        Just after -> allMembers teamObject (Just after) (acc <> subjects)
        Nothing -> pure (acc <> subjects)

-- | Keep every mirrored team current: those this process has mirrored, and
-- those Hanmoto's tenant already holds from an earlier process.
reconcileMeiboTeams :: Http.Manager -> Http.Request -> MeiboOwners -> IO ()
reconcileMeiboTeams manager endpoint owners = do
  hPutStrLn stderr "meibo team mirror: started"
  forever $ do
    outcome <- try @SomeException $ do
      stored <- runExceptT (mirroredTeams Nothing Set.empty)
      either (\failure -> hPutStrLn stderr ("meibo team mirror: listing mirrored teams failed: " <> show failure)) (const (pure ())) stored
      remembered <- knownTeams owners
      forM_ (Set.toList (Set.union remembered (either (const Set.empty) id stored))) $ \team -> do
        synced <- syncMeiboTeam manager endpoint owners team
        case synced of
          Left failure -> hPutStrLn stderr ("meibo team mirror: " <> Text.unpack team <> " failed: " <> show failure)
          Right (0, 0) -> pure ()
          Right (added, removed) -> hPutStrLn stderr ("meibo team mirror: " <> Text.unpack team <> " +" <> show added <> " -" <> show removed)
    either (\failure -> hPutStrLn stderr ("meibo team mirror: pass failed: " <> show failure)) pure outcome
    hFlush stderr
    threadDelay 30_000_000
  where
    mirroredTeams cursor acc = do
      reply <-
        ExceptT $
          queryProvider
            manager
            endpoint
            "/v1/relationships/query"
            (renderQuery True (("first", Just "100") : [("after", Just (encodeUtf8 value)) | Just value <- [cursor]]))
            (Http.RequestBodyLBS (encode (object ["consistency" .= object ["mode" .= ("fullyConsistent" :: Text)], "filter" .= object ["objectType" .= ("team" :: Text)]])))
      page <- either (const (throwError AuthorityUnavailable)) pure reply
      (objects, next) <- either (const (throwError AuthorityUnavailable)) pure (parseEither (memberPage teamObjectId) page)
      let found = Set.union acc (Set.fromList [team | Just team <- map teamIdOf objects])
      maybe (pure found) (\after -> mirroredTeams (Just after) found) next
    teamObjectId = withObject "En relationship" $ \tupleValue ->
      tupleValue .: "object" >>= withObject "En object" (.: "objectId")

-- | One page of a team's @member@ relationships: their subjects and the next cursor.
teamMemberPage :: Value -> Parser ([Subject], Maybe Text)
teamMemberPage = memberPage (withObject "En relationship" (\node -> node .: "subject" >>= readSubject "member"))

-- | One page of an En relationship query: decoded edges and the next cursor.
memberPage :: (Value -> Parser a) -> Value -> Parser ([a], Maybe Text)
memberPage decode = withObject "En relationship page" $ \reply -> do
  nodes <- reply .: "edges" >>= traverse (withObject "En edge" (.: "node"))
  values <- traverse decode nodes
  info <- reply .: "pageInfo"
  more <- info .: "hasNextPage"
  cursor <- info .:? "endCursor"
  pure (values, if more then cursor else Nothing)

parseSubject :: Text -> Maybe Subject
parseSubject identifier
  | Just agent <- Text.stripPrefix "agent:" identifier, isUser agent = Just (AgentSubject identifier)
  | Just team <- Text.stripPrefix "team:" identifier,
    not (Text.null team),
    Text.length team <= 128,
    Text.all (\c -> c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-' || c == '_') team =
      Just (TeamMembers identifier)
  | isUser identifier = Just (PersonSubject identifier)
  | otherwise = Nothing
  where
    isUser = either (const False) (const True) . KindID.parseText @"user"

ownerResponse :: Value -> Parser (Maybe Subject)
ownerResponse = withObject "En owner lookup" $ \reply -> do
  subjects <- reply .: "subjects" >>= traverse readOwner
  state <- reply .: "state" >>= withObject "En lookup state" (.: "status")
  pure $ case (state :: Text, subjects) of
    ("exhausted", [Just person]) -> Just person
    _ -> Nothing
  where
    readOwner = withObject "En owner" $ \entry -> do
      allowed <- entry .: "decision" >>= readDecision
      subject <- entry .: "subject" >>= withObject "En owner subject" (.: "objectId")
      pure $ case parseSubject subject of
        Just person@(PersonSubject _) | allowed -> Just person
        _ -> Nothing

fullyConsistent :: [Pair]
fullyConsistent =
  [ "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)],
    "context" .= object ["values" .= object []]
  ]

enPost :: Http.Manager -> Http.Request -> ByteString -> [Pair] -> (Value -> Parser a) -> ExceptT AuthorityFailure IO a
enPost manager endpoint route fields decode = ExceptT $ do
  result <- postProvider manager endpoint route "application/json" (Http.RequestBodyLBS (encode (object fields)))
  pure (result >>= either (const (Left AuthorityUnavailable)) Right . parseEither decode)

relationshipPage ::
  Http.Manager ->
  Http.Request ->
  Text ->
  Text ->
  Text ->
  (Value -> Parser Subject) ->
  PageRequest ->
  IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))
relationshipPage manager endpoint objectType objectId relation decodeSubject page = runExceptT $ do
  reply <- ExceptT (queryProvider manager endpoint "/v1/relationships/query" query (Http.RequestBodyLBS (encode payload)))
  either (pure . Left) (fmap Right . either (const (throwError AuthorityUnavailable)) pure . parseEither parsePage) reply
  where
    (sizeName, cursorName) = case page.direction of
      Forward -> ("first", "after")
      Backward -> ("last", "before")
    query =
      renderQuery True $
        (sizeName, Just (Bytes.pack (show page.pageSize)))
          : [(cursorName, Just (encodeUtf8 (cursorToText value))) | Just value <- [page.cursor]]
    payload =
      object
        [ "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)],
          "filter" .= object ["objectType" .= objectType, "objectId" .= objectId, "relation" .= relation]
        ]
    parsePage value = parseJSON @(Connection Value) value >>= traverse (withObject "En relationship" parseTuple)
    parseTuple tupleValue = do
      storedRelation <- tupleValue .: "relation"
      storedObject <- tupleValue .: "object"
      unless (storedRelation == relation && storedObject == objectRef objectType objectId) (fail "Unexpected En relationship scope")
      tupleValue .: "subject" >>= decodeSubject

readSubject :: Text -> Value -> Parser Subject
readSubject teamRelation = withObject "En relationship subject" $ \subject -> do
  kind <- subject .: "kind"
  objectType <- subject .: "objectType"
  identifier <- subject .: "objectId"
  case (kind :: Text, objectType :: Text) of
    ("id", "person") -> pure (PersonSubject identifier)
    ("id", "agent") -> pure (AgentSubject identifier)
    ("set", "team") -> do
      relation <- subject .: "relation"
      unless (relation == teamRelation) (fail "Unexpected team subject relation")
      pure (TeamMembers identifier)
    _ -> fail "Unexpected En relationship subject"

resourceRef :: Resource -> Value
resourceRef = \case
  NewPublication _ -> policyRef
  ExistingPublication publication -> objectRef "publication" (KindID.toText publication)
  ExistingCollection collection -> objectRef "collection" (KindID.toText collection)
  DeploymentPolicy -> policyRef
  Project project -> objectRef "project" (projectObjectId project)

policyRef :: Value
policyRef = objectRef "publication_policy" "hanmoto"

batchPair :: Principal -> (Permission, Resource) -> Value
batchPair principal (permission, resource) =
  object ["subject" .= subjectWire principal.subject, "permission" .= permissionName permission, "object" .= resourceRef resource]

batchResponse :: Int -> Value -> Parser [Bool]
batchResponse expected = withObject "En batch check" $ \reply -> do
  decisions <- reply .: "decisions" >>= traverse readDecision
  unless (length decisions == expected) (fail "Unexpected En batch decision count")
  pure decisions

objectRef :: Text -> Text -> Value
objectRef kind identifier = object ["objectType" .= kind, "objectId" .= identifier]

subjectWire :: Subject -> Value
subjectWire = \case
  PersonSubject identifier -> concrete "person" identifier
  AgentSubject identifier -> concrete "agent" identifier
  TeamMembers identifier ->
    object ["kind" .= ("set" :: Text), "objectType" .= ("team" :: Text), "objectId" .= identifier, "relation" .= ("member" :: Text)]

concrete :: Text -> Text -> Value
concrete kind identifier = object ["kind" .= ("id" :: Text), "objectType" .= kind, "objectId" .= identifier]

tuple :: Value -> Subject -> Relation -> Value
tuple target subject relation =
  object
    [ "object" .= target,
      "subject" .= subjectWire subject,
      "relation" .= relationName relation
    ]

policyTuple :: Value -> Value
policyTuple target =
  object
    [ "object" .= target,
      "subject" .= concrete "publication_policy" "hanmoto",
      "relation" .= ("policy" :: Text)
    ]

permissionName :: Permission -> Text
permissionName = \case
  Contribute -> "can_contribute"
  Create -> "can_create"
  Administer -> "can_administer"
  View -> "can_view"
  ViewGranted -> "direct_view"
  ViewHistory -> "can_view_history"
  Publish -> "can_publish"
  Manage -> "can_manage"
  Own -> "direct_erase"
  Erase -> "can_erase"
  ShareInternal -> "can_share_internal"
  ShareExternal -> "can_share_external"
  PublishInto -> "can_publish_into"
  Index -> "can_index"
  ReadEvents -> "can_read_events"
  Enroll -> "can_enroll"

-- | En identifies a project by its canonical namespace and name, such as
-- @shinzui/kikan@ for @mori://shinzui/kikan@. En accepts any nonempty ID.
projectObjectId :: Text -> Text
projectObjectId project = fromMaybe project (Text.stripPrefix "mori://" project)

directPermission :: Permission -> Maybe Text
directPermission = \case
  Contribute -> Just "can_publish"
  View -> Just "direct_view"
  ViewHistory -> Just "direct_view_history"
  Manage -> Just "direct_manage"
  Erase -> Just "direct_erase"
  ShareInternal -> Just "direct_share_internal"
  ShareExternal -> Just "direct_share_external"
  _ -> Nothing

relationName :: Relation -> Text
relationName = \case
  Owner -> "owner"
  Manager -> "manager"
  Editor -> "editor"
  Commenter -> "commenter"
  Viewer -> "viewer"

readDecision :: Value -> Parser Bool
readDecision = withObject "En decision" $ \decision ->
  decision .: "result" >>= \case
    "allowed" -> pure True
    "denied" -> pure False
    "conditional" -> pure False
    (_ :: Text) -> fail "Unknown En decision"

checkResponse :: Value -> Parser Bool
checkResponse = withObject "En check" $ \reply -> reply .: "decision" >>= readDecision

writeResponse :: Value -> Parser ()
writeResponse = withObject "En relationship write" $ \reply -> do
  _ <- reply .: "token" :: Parser Text
  pure ()

lookupResponse :: (Ord a) => Text -> (Text -> Either e a) -> Value -> Parser (Set.Set a, Maybe Text)
lookupResponse expected parse = withObject "En lookup page" $ \reply -> do
  identifiers <- reply .: "objects" >>= traverse readEntry
  next <- reply .: "state" >>= withObject "En lookup state" readState
  pure (Set.fromList [identifier | (identifier, True) <- identifiers], next)
  where
    readEntry = withObject "En lookup entry" $ \entry -> do
      allowed <- entry .: "decision" >>= readDecision
      identifier <- entry .: "object" >>= withObject "En object" readIdentifier
      pure (identifier, allowed)
    readIdentifier ref = do
      kind <- ref .: "objectType" :: Parser Text
      unless (kind == expected) (fail "Unexpected En lookup object type")
      raw <- ref .: "objectId"
      either (const (fail "Invalid identity from En")) pure (parse raw)
    readState state =
      state .: "status" >>= \case
        "exhausted" -> pure Nothing
        "hasMore" -> Just <$> state .: "cursor"
        "truncated" -> Just <$> state .: "cursor"
        (_ :: Text) -> fail "Unknown En lookup state"
