{-# LANGUAGE UndecidableInstances #-}

module Hanmoto.Api.Page
  ( PageResponses,
    PageOutcome (..),
    Paged,
    fromOutcome,
    invalidFilter,
    cursorRejected,
  )
where

import Data.SOP (I (..), NS (..))
import Data.Text (Text)
import GHC.TypeLits (Symbol)
import Hanmoto.Api.Result qualified as Result
import Relay.Pagination (Connection, CursorError, Direction (..), PageRequest (..))
import Relay.Pagination.Servant (RelayPageError (..))
import Servant.API (JSON)
import Servant.API.MultiVerb (AsUnion (..), MultiVerb, RespondAs)

type PageResponses (description :: Symbol) a =
  '[ RespondAs JSON 200 description (Connection a),
     RespondAs JSON 400 "Invalid pagination or filter" RelayPageError,
     RespondAs Result.ProblemJson 401 "Authentication required" Result.Problem,
     RespondAs Result.ProblemJson 403 "Permission required" Result.Problem,
     RespondAs Result.ProblemJson 404 "Publication or revision unavailable" Result.Problem,
     RespondAs Result.ProblemJson 500 "Internal fault" Result.Problem,
     RespondAs Result.ProblemJson 503 "Dependency unavailable" Result.Problem
   ]

data PageOutcome a
  = PageOk !(Connection a)
  | PageInvalid !RelayPageError
  | PageUnauthenticated !Result.Problem
  | PageForbidden !Result.Problem
  | PageNotFound !Result.Problem
  | PageInternal !Result.Problem
  | PageUnavailable !Result.Problem
  deriving stock (Eq, Show)

type Paged method description a =
  MultiVerb method '[JSON, Result.ProblemJson] (PageResponses description a) (PageOutcome a)

instance AsUnion (PageResponses description a) (PageOutcome a) where
  toUnion = \case
    PageOk value -> Z (I value)
    PageInvalid value -> S (Z (I value))
    PageUnauthenticated value -> S (S (Z (I value)))
    PageForbidden value -> S (S (S (Z (I value))))
    PageNotFound value -> S (S (S (S (Z (I value)))))
    PageInternal value -> S (S (S (S (S (Z (I value))))))
    PageUnavailable value -> S (S (S (S (S (S (Z (I value)))))))
  fromUnion = \case
    Z (I value) -> PageOk value
    S (Z (I value)) -> PageInvalid value
    S (S (Z (I value))) -> PageUnauthenticated value
    S (S (S (Z (I value)))) -> PageForbidden value
    S (S (S (S (Z (I value))))) -> PageNotFound value
    S (S (S (S (S (Z (I value)))))) -> PageInternal value
    S (S (S (S (S (S (Z (I value))))))) -> PageUnavailable value
    S (S (S (S (S (S (S impossible)))))) -> case impossible of {}

fromOutcome :: Result.Outcome (Connection a) -> PageOutcome a
fromOutcome = \case
  Result.Success connection -> PageOk connection
  Result.BadRequest value -> PageInvalid (RelayPageError value.code value.detail False Nothing)
  Result.Unauthenticated value -> PageUnauthenticated value
  Result.Forbidden value -> PageForbidden value
  Result.NotFound value -> PageNotFound value
  Result.InternalFault value -> PageInternal value
  Result.Unavailable value -> PageUnavailable value
  Result.Conflict _ -> unexpected
  Result.LimitExceeded _ -> unexpected
  where
    unexpected = PageInternal (Result.problem Result.internalError "The service could not complete the page request")

invalidFilter :: Text -> Text -> RelayPageError
invalidFilter parameter message = RelayPageError "invalid_filter" message False (Just parameter)

cursorRejected :: PageRequest -> CursorError -> RelayPageError
cursorRejected request _ =
  RelayPageError "invalid_cursor" "The cursor does not apply to this listing" False (Just parameter)
  where
    parameter = case request.direction of
      Forward -> "after"
      Backward -> "before"
