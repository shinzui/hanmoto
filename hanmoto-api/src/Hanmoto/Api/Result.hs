{-# LANGUAGE DeriveAnyClass #-}
{-# LANGUAGE UndecidableInstances #-}

module Hanmoto.Api.Result
  ( Outcome (..),
    Responses,
    Problem (..),
    ProblemJson,
  )
where

import Data.Aeson (FromJSON (..), Options (..), ToJSON (..), defaultOptions, eitherDecode, encode, genericParseJSON, genericToJSON)
import Data.OpenApi (ToSchema (..), genericDeclareNamedSchema)
import Data.OpenApi qualified as Schema
import Data.SOP (I (..), NS (..))
import Data.Text (Text)
import GHC.Generics (Generic)
import GHC.TypeLits (Symbol)
import Network.HTTP.Media ((//))
import Servant.API (Accept (..), JSON, MimeRender (..), MimeUnrender (..))
import Servant.API.MultiVerb (AsUnion (..), RespondAs)

data Problem = Problem
  { problemType :: !Text,
    title :: !Text,
    status :: !Int,
    detail :: !Text,
    code :: !Text,
    retryable :: !Bool,
    actualCurrent :: !(Maybe Text)
  }
  deriving stock (Eq, Show, Generic)

problemField :: String -> String
problemField "problemType" = "type"
problemField name = name

instance ToJSON Problem where
  toJSON = genericToJSON defaultOptions {fieldLabelModifier = problemField}

instance FromJSON Problem where
  parseJSON = genericParseJSON defaultOptions {fieldLabelModifier = problemField}

instance ToSchema Problem where
  declareNamedSchema = genericDeclareNamedSchema Schema.defaultSchemaOptions {Schema.fieldLabelModifier = problemField}

data ProblemJson

instance Accept ProblemJson where
  contentType _ = "application" // "problem+json"

instance MimeRender ProblemJson Problem where
  mimeRender _ = encode

instance MimeUnrender ProblemJson Problem where
  mimeUnrender _ = eitherDecode

data Outcome a
  = Success a
  | BadRequest !Problem
  | Unauthenticated !Problem
  | Forbidden !Problem
  | NotFound !Problem
  | Conflict !Problem
  | LimitExceeded !Problem
  | Unavailable !Problem
  deriving stock (Eq, Show)

type Responses (description :: Symbol) a =
  '[ RespondAs JSON 200 description a,
     RespondAs ProblemJson 400 "Invalid request" Problem,
     RespondAs ProblemJson 401 "Authentication required" Problem,
     RespondAs ProblemJson 403 "Permission required" Problem,
     RespondAs ProblemJson 404 "Publication or revision unavailable" Problem,
     RespondAs ProblemJson 409 "Conflict" Problem,
     RespondAs ProblemJson 413 "Publication limit exceeded" Problem,
     RespondAs ProblemJson 503 "Dependency unavailable" Problem
   ]

instance AsUnion (Responses description a) (Outcome a) where
  toUnion = \case
    Success value -> Z (I value)
    BadRequest value -> S (Z (I value))
    Unauthenticated value -> S (S (Z (I value)))
    Forbidden value -> S (S (S (Z (I value))))
    NotFound value -> S (S (S (S (Z (I value)))))
    Conflict value -> S (S (S (S (S (Z (I value))))))
    LimitExceeded value -> S (S (S (S (S (S (Z (I value)))))))
    Unavailable value -> S (S (S (S (S (S (S (Z (I value))))))))
  fromUnion = \case
    Z (I value) -> Success value
    S (Z (I value)) -> BadRequest value
    S (S (Z (I value))) -> Unauthenticated value
    S (S (S (Z (I value)))) -> Forbidden value
    S (S (S (S (Z (I value))))) -> NotFound value
    S (S (S (S (S (Z (I value)))))) -> Conflict value
    S (S (S (S (S (S (Z (I value))))))) -> LimitExceeded value
    S (S (S (S (S (S (S (Z (I value)))))))) -> Unavailable value
    S (S (S (S (S (S (S (S impossible))))))) -> case impossible of {}
