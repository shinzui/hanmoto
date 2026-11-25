module Hanmoto.Api (ServiceApi (..), module Servant.Health) where

import GHC.Generics (Generic)
import Hanmoto.Api.Publication (ManagementRoutes)
import Servant.API (NamedRoutes, (:>))
import Servant.API.Generic ((:-))
import Servant.Health

data ServiceApi mode = ServiceApi
  { health :: mode :- "health" :> NamedRoutes HealthApi,
    management :: mode :- "v1" :> "publications" :> NamedRoutes ManagementRoutes
  }
  deriving stock (Generic)
