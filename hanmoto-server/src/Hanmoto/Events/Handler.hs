-- | Serve the hanmoto.v1 fact log over HTTP.
--
-- The route needs a fresh @can_read_events@ decision on the deployment policy.
module Hanmoto.Events.Handler (eventServer) where

import Data.Aeson (Value (Null), decodeStrict)
import Data.Maybe (fromMaybe)
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Api.Page (invalidFilter)
import Hanmoto.Events.Api
import Hanmoto.Integration.Events qualified as Integration
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management (Management, authorize, readPage, routePage)
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT)

eventServer :: Maybe Management -> EventRoutes (AsServerT Handler)
eventServer settings =
  EventRoutes
    { list = \bearer proof page types ->
        routePage settings bearer proof $ \environment caller -> do
          authorize environment True caller Auth.ReadEvents Auth.DeploymentPolicy
          if all (`elem` Integration.publicEventTypes) types
            then readPage environment page entry (Integration.readFactPage types page)
            else pure (Left (invalidFilter "type" "Unknown hanmoto.v1 event type"))
    }

entry :: Integration.FactRow -> EventEntry
entry row =
  EventEntry
    { messageId = row.messageId,
      source = Integration.integrationSource,
      eventType = row.eventType,
      schemaVersion = fromIntegral row.schemaVersion,
      publication = row.publication,
      occurredAt = row.occurredAt,
      payload = FactPayload (fromMaybe Null (decodeStrict (encodeUtf8 row.payload)))
    }
