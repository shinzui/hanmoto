module Hanmoto.Server.Shomei
  ( ShomeiPolicy (..),
    Session (..),
    authenticateShomei,
  )
where

import Control.Monad (guard)
import Data.Aeson (Value, withObject, (.:), (.:?))
import Data.Aeson.Types (Parser, parseEither)
import Data.KindID qualified as KindID
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (encodeUtf8)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Hanmoto.Server.Authority (AuthorityFailure (..))
import Hanmoto.Server.ProviderHttp (postProvider)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (renderSimpleQuery)

data ShomeiPolicy = ShomeiPolicy
  { issuer :: !Text,
    audience :: !Text,
    agentScope :: !Text
  }

data Session
  = MemberSession !Text
  | AgentSession !Text !Text !(Maybe Text)
  deriving stock (Eq, Show)

authenticateShomei :: Http.Manager -> Http.Request -> ShomeiPolicy -> Text -> IO (Either AuthorityFailure Session)
authenticateShomei manager endpoint policy bearer
  | Text.length bearer > 16_384 = pure (Left InvalidCredentials)
  | otherwise = do
      result <-
        postProvider manager endpoint "/oauth/introspect" "application/x-www-form-urlencoded" $
          Http.RequestBodyBS (renderSimpleQuery False [("token", encodeUtf8 bearer), ("token_type_hint", "access_token")])
      now <- floor <$> getPOSIXTime
      pure $ result >>= either (const (Left AuthorityUnavailable)) id . parseEither (introspection policy now)

introspection :: ShomeiPolicy -> Integer -> Value -> Parser (Either AuthorityFailure Session)
introspection policy now = withObject "Shomei introspection" $ \reply -> do
  active <- reply .: "active"
  if not active
    then pure (Left InvalidCredentials)
    else do
      tokenType <- reply .: "token_type"
      case tokenType :: Text of
        "refresh_token" -> pure (Left InvalidCredentials)
        "Bearer" -> do
          kind <- reply .: "session_kind" :: Parser Text
          subject <- reply .: "sub"
          session <- reply .: "sid"
          issuer <- reply .: "iss"
          audience <- reply .: "aud"
          issued <- reply .: "iat"
          expires <- reply .: "exp"
          scope <- reply .: "scope"
          actor <- traverse (withObject "Shomei actor" (.: "sub")) =<< reply .:? "act"
          pure $ maybe (Left InvalidCredentials) Right $ do
            guard (issuer == policy.issuer && audience == policy.audience && issued <= now && now < expires)
            guard (either (const False) (const True) (KindID.parseText @"session" session))
            guard (validUser subject)
            case (kind, actor) of
              ("interactive", Nothing) -> Just (MemberSession subject)
              ("machine", Nothing) | scoped scope -> Just (AgentSession subject session Nothing)
              ("delegated", Just agent)
                | scoped scope && agent /= subject && validUser agent ->
                    Just (AgentSession agent session (Just subject))
              _ -> Nothing
        _ -> fail "Unknown Shomei token type"
  where
    scoped = elem policy.agentScope . Text.words
    validUser = either (const False) (const True) . KindID.parseText @"user"
