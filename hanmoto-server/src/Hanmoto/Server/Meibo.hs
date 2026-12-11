-- | Resolve an agent's publication owner from Meibo, an optional directory.
--
-- Meibo is an optional integration, off unless an operator configures it. A
-- standalone deployment normally finds an agent's accountable person in its
-- own En tenant. When Meibo is configured, the owner of the agents in its
-- 'AgentScope' (every agent, or the ones an operator lists) comes instead from
-- Meibo's organization-scoped accountable-owner read. Meibo answers in its own
-- principal ids, so the owner is mapped back to the Shōmei subject Hanmoto
-- grants by:
--
-- * a person owner becomes 'PersonSubject' with the person's linked Shōmei user id;
-- * a team owner becomes 'TeamMembers' @team:meibo-\<team id\>@. Hanmoto's tenant
--   holds that team's members, mirrored from Meibo's flattened roster
--   ('teamRoster'); "Hanmoto.Server.En" writes them.
--
-- Agents outside the scope keep the En path. For an agent in scope a refused
-- owner never falls back to En: the caller gets no owner, so a new publication
-- is refused. An unreachable Meibo fails only creating a publication.
module Hanmoto.Server.Meibo
  ( MeiboConfig (..),
    MeiboOwners,
    AgentScope (..),
    newMeiboOwners,
    MeiboOwner (..),
    meiboOwnerFor,
    inScope,
    teamRoster,
    rememberTeam,
    knownTeams,

    -- * Pure decisions, exported for tests
    OwnerRead (..),
    OwnerTarget (..),
    Expectation (..),
    RosterMember (..),
    ownerDecision,
    rosterSubjects,
    teamSubject,
    teamIdOf,
  )
where

import Control.Exception (try)
import Control.Monad (forM, unless)
import Control.Monad.Except (ExceptT (..), runExceptT, throwError)
import Control.Monad.IO.Class (liftIO)
import Data.Aeson (FromJSON (..), Value, eitherDecode, withObject, (.:), (.:?))
import Data.Aeson.Types (Parser, parseEither)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Time (UTCTime, addUTCTime, getCurrentTime)
import Hanmoto.Server.Authority (AuthorityFailure (..), Subject (..))
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (Header, Status, hAccept, hAuthorization, hContentType, status200, status403, status404, urlEncode)

data MeiboConfig = MeiboConfig
  { -- | Meibo's API origin, e.g. @http://meibo.personal.svc.cluster.local@.
    url :: !Text,
    -- | Shōmei's origin; Hanmoto's Meibo reader exchanges client credentials at @/oauth/token@.
    shomeiUrl :: !Text,
    clientId :: !Text,
    clientSecret :: !Text,
    -- | The Meibo organization whose owner read is trusted.
    organization :: !Text,
    -- | The Meibo datastore every owner read must come from.
    datastore :: !Text,
    -- | The agents whose owner comes from Meibo.
    agents :: !AgentScope
  }

-- | Which agents take their owner from Meibo: all of them, or only the listed
-- Shōmei user ids. Unlisted agents keep the En path.
data AgentScope = AllAgents | OnlyAgents !(Set Text)
  deriving stock (Eq, Show)

inScope :: AgentScope -> Text -> Bool
inScope AllAgents _ = True
inScope (OnlyAgents listed) agent = Set.member agent listed

data MeiboOwners = MeiboOwners
  { config :: !MeiboConfig,
    manager :: !Http.Manager,
    meibo :: !Http.Request,
    shomei :: !Http.Request,
    token :: !(IORef (Maybe (Text, UTCTime))),
    -- | The highest directory revision an accepted owner read has shown.
    revision :: !(IORef Integer),
    -- | Meibo teams this process has mirrored, so one whose roster empties
    -- keeps being reconciled.
    teams :: !(IORef (Set Text))
  }

newMeiboOwners :: Http.Manager -> MeiboConfig -> IO MeiboOwners
newMeiboOwners manager config = do
  meibo <- Http.parseRequest (Text.unpack config.url)
  shomei <- Http.parseRequest (Text.unpack config.shomeiUrl)
  MeiboOwners config manager meibo shomei <$> newIORef Nothing <*> newIORef 0 <*> newIORef Set.empty

-- | What Hanmoto requires of Meibo's answer.
data Expectation = Expectation
  { organization :: !Text,
    agent :: !Text,
    datastore :: !Text,
    -- | The revision an earlier accepted read showed; Meibo's view must not go back.
    seenRevision :: !Integer
  }

-- | The fields of Meibo's @AgentOwnerView@ that decide provisioning.
data OwnerRead = OwnerRead
  { organization :: !Text,
    agent :: !Text,
    agentLifecycle :: !Text,
    datastore :: !Text,
    revision :: !Integer,
    -- | Principal id, kind, lifecycle and organization membership, when the
    -- ownership state is @assigned@.
    owner :: !(Maybe (Text, Text, Text, Bool))
  }
  deriving stock (Eq, Show)

instance FromJSON OwnerRead where
  parseJSON = withObject "Meibo agent owner" $ \view -> do
    owner <- view .: "ownership" >>= withObject "Meibo ownership" assigned
    OwnerRead
      <$> view .: "organization_id"
      <*> view .: "agent_id"
      <*> view .: "agent_lifecycle"
      <*> view .: "datastore_id"
      <*> view .: "directory_revision"
      <*> pure owner
    where
      assigned fields = do
        state <- fields .: "state"
        if (state :: Text) == "assigned"
          then fields .: "owner" >>= withObject "Meibo accountable owner" accountable
          else pure Nothing
      accountable found =
        fmap Just $
          (,,,)
            <$> found .: "principal_id"
            <*> found .: "kind"
            <*> found .: "lifecycle"
            <*> found .: "organization_member"

data OwnerTarget = OwnerPerson !Text | OwnerTeam !Text
  deriving stock (Eq, Show)

-- | Accept an owner only when it is assigned, active and an explicit
-- organization member, the agent is active, and the read answers for the
-- expected organization, agent and datastore at a revision no older than one
-- already accepted.
ownerDecision :: Expectation -> OwnerRead -> Either Text OwnerTarget
ownerDecision expected answer
  | answer.organization /= expected.organization || answer.agent /= expected.agent = Left "the read answers for another organization or agent"
  | answer.datastore /= expected.datastore = Left "the read comes from another datastore"
  | answer.revision < expected.seenRevision = Left "the directory revision went backwards"
  | answer.agentLifecycle /= "active" = Left "the agent is not active"
  | otherwise = case answer.owner of
      Nothing -> Left "the agent has no assigned owner"
      Just (_, _, lifecycle, _) | lifecycle /= "active" -> Left "the owner is not active"
      Just (_, _, _, False) -> Left "the owner is not an organization member"
      Just (principal, "person", _, _) -> Right (OwnerPerson principal)
      Just (principal, "team", _, _) -> Right (OwnerTeam principal)
      Just _ -> Left "the owner has an unknown kind"

-- | Hanmoto's subject for a Meibo team's members. The prefix keeps mirrored
-- teams apart from teams operators define in Hanmoto's tenant.
teamSubject :: Text -> Subject
teamSubject team = TeamMembers ("team:meibo-" <> team)

-- | The Meibo team id behind a mirrored team's En object id.
teamIdOf :: Text -> Maybe Text
teamIdOf = Text.stripPrefix "team:meibo-"

-- | An agent's owner as Meibo gave it, or why Meibo gave none.
data MeiboOwner = MeiboPerson !Subject | MeiboTeam !Text !Subject | MeiboRefused !Text
  deriving stock (Eq, Show)

-- | 'Nothing' when the agent (a Shōmei user id) is outside the configured scope.
meiboOwnerFor :: MeiboOwners -> Text -> Maybe (IO (Either AuthorityFailure MeiboOwner))
meiboOwnerFor owners agent
  | inScope owners.config.agents agent = Just (runExceptT (resolve owners agent))
  | otherwise = Nothing

resolve :: MeiboOwners -> Text -> ExceptT AuthorityFailure IO MeiboOwner
resolve owners agent = do
  principal <- get owners ("/v1/principals/by-credential/" <> segment agent) (withObject "Meibo principal" (.: "principal_id"))
  case principal of
    Nothing -> pure (MeiboRefused "the agent is not linked in Meibo")
    Just agentId -> do
      answer <- get owners ("/v1/organizations/" <> segment owners.config.organization <> "/agents/" <> segment agentId <> "/owner") parseJSON
      case answer of
        Nothing -> pure (MeiboRefused "Meibo refused the owner read")
        Just found -> do
          seen <- liftIO (readIORef owners.revision)
          case ownerDecision (Expectation owners.config.organization agentId owners.config.datastore seen) found of
            Left reason -> pure (MeiboRefused reason)
            Right target -> do
              liftIO (atomicModifyIORef' owners.revision (\current -> (max current found.revision, ())))
              case target of
                OwnerTeam team -> pure (MeiboTeam team (teamSubject team))
                OwnerPerson person ->
                  maybe (MeiboRefused "the owner has no linked Shōmei account") (MeiboPerson . PersonSubject)
                    <$> credential owners person

rememberTeam :: MeiboOwners -> Text -> IO ()
rememberTeam owners team = atomicModifyIORef' owners.teams (\known -> (Set.insert team known, ()))

knownTeams :: MeiboOwners -> IO (Set Text)
knownTeams owners = readIORef owners.teams

-- | The linked Shōmei user id of a Meibo principal, if it has one.
credential :: MeiboOwners -> Text -> ExceptT AuthorityFailure IO (Maybe Text)
credential owners principal =
  get owners ("/v1/principals/" <> segment principal <> "/credential") (withObject "Meibo credential link" (.: "shomei_sub"))

data RosterMember = RosterMember
  { principal :: !Text,
    kind :: !Text,
    lifecycle :: !Text
  }
  deriving stock (Eq, Show)

instance FromJSON RosterMember where
  parseJSON = withObject "Meibo principal" $ \view ->
    RosterMember <$> view .: "principal_id" <*> view .: "kind" <*> view .: "lifecycle"

-- | The subjects Hanmoto's team holds: the active people and agents of the
-- flattened roster that have a linked Shōmei account. Services, connectors
-- and nested team entries never hold a publication role.
rosterSubjects :: [(RosterMember, Maybe Text)] -> Set Subject
rosterSubjects members =
  Set.fromList
    [ subject
    | (member, Just user) <- members,
      member.lifecycle == "active",
      subject <- case member.kind of
        "person" -> [PersonSubject user]
        "agent" -> [AgentSubject ("agent:" <> user)]
        _ -> []
    ]

-- | The subjects a Meibo team's members map to in Hanmoto's tenant.
teamRoster :: MeiboOwners -> Text -> IO (Either AuthorityFailure (Set Subject))
teamRoster owners team = runExceptT $ do
  members <- pages Nothing []
  linked <-
    forM members $ \member ->
      if member.kind `elem` ["person", "agent"] && member.lifecycle == "active"
        then (member,) <$> credential owners member.principal
        else pure (member, Nothing)
  pure (rosterSubjects linked)
  where
    pages cursor acc = do
      page <-
        get
          owners
          ("/v1/teams/" <> segment team <> "/members?expand=true&first=100" <> maybe "" ("&cursor=" <>) (segment <$> cursor))
          ( withObject "Meibo roster page" $ \connection -> do
              nodes <- connection .: "edges" >>= traverse (withObject "Meibo roster edge" (.: "node"))
              next <- connection .: "pageInfo" >>= withObject "Meibo page info" (\info -> (,) <$> info .: "hasNextPage" <*> info .:? "endCursor")
              pure (nodes, next)
          )
      case page of
        Nothing -> throwError AuthorityUnavailable
        Just (nodes, (True, Just next)) -> pages (Just next) (acc <> nodes)
        Just (nodes, _) -> pure (acc <> nodes)

-- | GET a Meibo resource. A 403 or 404 is a definite refusal ('Nothing'); any
-- other failure leaves the authority unavailable.
get :: MeiboOwners -> Text -> (Value -> Parser a) -> ExceptT AuthorityFailure IO (Maybe a)
get owners path decode = do
  bearer <- serviceToken owners
  (status, body) <- ExceptT (send owners.manager owners.meibo "GET" (encodeUtf8 path) [(hAuthorization, "Bearer " <> encodeUtf8 bearer)] Nothing)
  decided status body
  where
    decided status body
      | status == status200 = either (const (throwError AuthorityUnavailable)) (pure . Just) (body >>= parseEither decode)
      | status `elem` [status403, status404] = pure Nothing
      | otherwise = throwError AuthorityUnavailable

-- | A @meibo:read@ token for Hanmoto's own Meibo service principal, reused
-- until a minute before it expires.
serviceToken :: MeiboOwners -> ExceptT AuthorityFailure IO Text
serviceToken owners = do
  now <- liftIO getCurrentTime
  cached <- liftIO (readIORef owners.token)
  case cached of
    Just (value, expires) | now < expires -> pure value
    _ -> do
      let basic = Http.applyBasicAuth (urlEncode True (encodeUtf8 owners.config.clientId)) (urlEncode True (encodeUtf8 owners.config.clientSecret))
      (status, body) <-
        ExceptT $
          send owners.manager (basic owners.shomei) "POST" "/oauth/token" [(hContentType, "application/x-www-form-urlencoded")] (Just "grant_type=client_credentials&scope=meibo%3Aread")
      unless (status == status200) (throwError AuthorityUnavailable)
      (value, lifetime) <-
        either (const (throwError AuthorityUnavailable)) pure $
          body >>= parseEither (withObject "Shomei token" (\reply -> (,) <$> reply .: "access_token" <*> reply .: "expires_in"))
      let expires = addUTCTime (fromIntegral (max 0 ((lifetime :: Int) - 60))) now
      liftIO (writeIORef owners.token (Just (value, expires)))
      pure value

send :: Http.Manager -> Http.Request -> ByteString -> ByteString -> [Header] -> Maybe ByteString -> IO (Either AuthorityFailure (Status, Either String Value))
send manager endpoint method target headers body = do
  let (path, query) = Bytes.break (== 63) target
      outgoing =
        endpoint
          { Http.method = method,
            Http.path = Bytes.dropWhileEnd (== 47) (Http.path endpoint) <> path,
            Http.queryString = query,
            Http.requestHeaders = (hAccept, "application/json") : headers <> Http.requestHeaders endpoint,
            Http.requestBody = maybe mempty Http.RequestBodyBS body,
            Http.redirectCount = 0,
            Http.responseTimeout = Http.responseTimeoutMicro 5_000_000,
            Http.checkResponse = \_ _ -> pure ()
          }
  reply <- try @Http.HttpException $
    Http.withResponse outgoing manager $ \response -> do
      let limit = 1_000_000
      raw <- Http.brReadSome (Http.responseBody response) limit
      pure $
        if Lazy.length raw >= fromIntegral limit
          then Left AuthorityUnavailable
          else Right (Http.responseStatus response, eitherDecode raw)
  pure (either (const (Left AuthorityUnavailable)) id reply)

-- | Percent-encode one path or query segment.
segment :: Text -> Text
segment = decodeUtf8 . urlEncode True . encodeUtf8
