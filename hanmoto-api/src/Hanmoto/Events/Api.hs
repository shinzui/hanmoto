{-# LANGUAGE DeriveAnyClass #-}

-- | The hanmoto.v1 facts over HTTP, for consumers that run no Kafka broker.
--
-- The route needs @can_read_events@ on the deployment policy, granted by the
-- @event_reader@ relation, which grants nothing on any publication. Entries
-- carry the same message identity and payload as the Kafka carrier.
module Hanmoto.Events.Api
  ( EventRoutes (..),
    EventEntry (..),
    FactPayload (..),
  )
where

import Control.Lens ((&), (?~))
import Data.Aeson (FromJSON, ToJSON, Value)
import Data.OpenApi (AdditionalProperties (..), NamedSchema (..), OpenApiType (..), OpenApiTypeValue (..), ToSchema (..), additionalProperties, description, type_)
import Data.Text (Text)
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Hanmoto.Api.Page (Paged)
import Hanmoto.Api.Publication (Credentials)
import Relay.Pagination.Servant (RelayPage)
import Servant.API (QueryParams, StdMethod (GET), (:-), (:>))

newtype EventRoutes mode = EventRoutes
  { list ::
      mode
        :- Credentials
             ( RelayPage 20 100
                 :> QueryParams "type" Text
                 :> Paged 'GET "Publication facts in commit order; resume after the last endCursor" EventEntry
             )
  }
  deriving stock (Generic)

-- | Deduplicate on source and message ID, exactly as for the Kafka carrier.
data EventEntry = EventEntry
  { messageId :: !Text,
    source :: !Text,
    eventType :: !Text,
    schemaVersion :: !Int,
    publication :: !Text,
    occurredAt :: !UTCTime,
    payload :: !FactPayload
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON, ToSchema)

-- | The fact's JSON payload, byte-identical to the Kafka message value. Its
-- fields depend on the event type and are documented in the user guide.
newtype FactPayload = FactPayload Value
  deriving stock (Eq, Show)
  deriving newtype (FromJSON, ToJSON)

instance ToSchema FactPayload where
  declareNamedSchema _ =
    pure $
      NamedSchema (Just "FactPayload") $
        mempty
          & type_ ?~ OpenApiTypeSingle OpenApiObject
          & additionalProperties ?~ AdditionalPropertiesAllowed True
          & description ?~ "The hanmoto.v1 payload for the entry's event type: publication, actor, occurredAt, an optional agentSession and the fact's identities."
