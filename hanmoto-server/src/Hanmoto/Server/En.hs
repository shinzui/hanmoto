module Hanmoto.Server.En (bindEn) where

import Control.Exception (try)
import Control.Monad (unless)
import Control.Monad.Except (ExceptT (..), runExceptT, throwError)
import Data.Aeson (Value, eitherDecode, encode, object, withObject, (.:), (.=))
import Data.Aeson.Types (Pair, Parser, parseEither)
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.KindID qualified as KindID
import Data.Set qualified as Set
import Data.Text (Text)
import Hanmoto.Publication.Identity (PublicationId)
import Hanmoto.Server.Authority
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (hAccept, hContentType, status200)

-- The configured request targets a private En v1 endpoint. A caller's
-- Shomei credential never travels to En. Identity and subject resolution
-- are supplied by the surrounding deployment's Authority.
bindEn :: Http.Manager -> Http.Request -> Authority -> Authority
bindEn manager endpoint authority =
  authority
    { check = \principal permission resource -> runExceptT $ do
        let (kind, identifier) = case resource of
              NewPublication _ -> ("publication_policy", "hanmoto")
              ExistingPublication publication -> ("publication", KindID.toText publication)
        allowed <- post "/v1/check" (common principal permission <> ["object" .= objectRef kind identifier]) checkResponse
        unless allowed (throwError Denied),
      lookup = \principal permission -> runExceptT (pages (common principal permission) Set.empty Set.empty Nothing),
      changeRelations = \publication _ changes ->
        runExceptT $
          post
            "/v1/relationships"
            [ "tuples" .= [tuple publication subject relation | PutRelation subject relation <- changes],
              "deletes" .= [tuple publication subject relation | RemoveRelation subject relation <- changes]
            ]
            writeResponse
    }
  where
    post :: ByteString -> [Pair] -> (Value -> Parser a) -> ExceptT AuthorityFailure IO a
    post route fields decode = ExceptT (requestJson manager endpoint route (object fields) decode)
    pages query seen accumulated cursor = do
      (identifiers, next) <-
        post "/v1/lookup" (query <> ["objectType" .= ("publication" :: Text), "limit" .= (100 :: Int), "cursor" .= cursor]) lookupResponse
      let results = Set.union accumulated identifiers
      case next of
        Nothing -> pure results
        Just value
          | Set.member value seen -> throwError AuthorityUnavailable
          | otherwise -> pages query (Set.insert value seen) results (Just value)

    common principal permission =
      [ "subject" .= subjectWire principal.subject,
        "permission" .= permissionName permission,
        "consistency" .= object ["mode" .= ("fullyConsistent" :: Text)],
        "context" .= object ["values" .= object []]
      ]

requestJson :: Http.Manager -> Http.Request -> ByteString -> Value -> (Value -> Parser a) -> IO (Either AuthorityFailure a)
requestJson manager endpoint route payload decode = do
  response <- try @Http.HttpException $
    Http.withResponse request manager $ \reply ->
      if Http.responseStatus reply == status200
        then do
          let limit = 1_000_000
          body <- Http.brReadSome (Http.responseBody reply) limit
          pure $
            if Lazy.length body >= fromIntegral limit
              then Left AuthorityUnavailable
              else either (const (Left AuthorityUnavailable)) Right (eitherDecode body >>= parseEither decode)
        else pure (Left AuthorityUnavailable)
  pure (either (const (Left AuthorityUnavailable)) id response)
  where
    request =
      endpoint
        { Http.method = "POST",
          Http.path = Bytes.dropWhileEnd (== 47) (Http.path endpoint) <> route,
          Http.queryString = "",
          Http.requestHeaders = [(hContentType, "application/json"), (hAccept, "application/json")] <> Http.requestHeaders endpoint,
          Http.requestBody = Http.RequestBodyLBS (encode payload),
          Http.redirectCount = 0,
          Http.responseTimeout = Http.responseTimeoutMicro 5_000_000,
          Http.checkResponse = \_ _ -> pure ()
        }

objectRef :: Text -> Text -> Value
objectRef kind identifier = object ["objectType" .= kind, "objectId" .= identifier]

subjectWire :: Subject -> Value
subjectWire = \case
  PersonSubject identifier -> concrete "person" identifier
  AgentSubject identifier -> concrete "agent" identifier
  TeamMembers identifier ->
    object ["kind" .= ("set" :: Text), "objectType" .= ("team" :: Text), "objectId" .= identifier, "relation" .= ("member" :: Text)]
  where
    concrete :: Text -> Text -> Value
    concrete kind identifier = object ["kind" .= ("id" :: Text), "objectType" .= kind, "objectId" .= identifier]

tuple :: PublicationId -> Subject -> Relation -> Value
tuple publication subject relation =
  object
    [ "object" .= objectRef "publication" (KindID.toText publication),
      "subject" .= subjectWire subject,
      "relation" .= relationName relation
    ]

permissionName :: Permission -> Text
permissionName = \case
  Create -> "can_create"
  View -> "can_view"
  ViewHistory -> "can_view_history"
  Publish -> "can_publish"
  Manage -> "can_manage"
  Erase -> "can_erase"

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

lookupResponse :: Value -> Parser (Set.Set PublicationId, Maybe Text)
lookupResponse = withObject "En lookup page" $ \reply -> do
  identifiers <- reply .: "objects" >>= traverse readEntry
  next <- reply .: "state" >>= withObject "En lookup state" readState
  pure (Set.fromList [identifier | (identifier, True) <- identifiers], next)
  where
    readEntry = withObject "En lookup entry" $ \entry -> do
      allowed <- entry .: "decision" >>= readDecision
      identifier <- entry .: "object" >>= withObject "En object" readPublication
      pure (identifier, allowed)
    readPublication ref = do
      kind <- ref .: "objectType" :: Parser Text
      unless (kind == "publication") (fail "Unexpected En lookup object type")
      raw <- ref .: "objectId"
      either (const (fail "Invalid publication identity from En")) pure (KindID.parseText @"pub" raw)
    readState state =
      state .: "status" >>= \case
        "exhausted" -> pure Nothing
        "hasMore" -> Just <$> state .: "cursor"
        "truncated" -> Just <$> state .: "cursor"
        (_ :: Text) -> fail "Unknown En lookup state"
