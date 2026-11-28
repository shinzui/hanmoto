module Hanmoto.Api (ServiceApi (..), module Servant.Health) where

import GHC.Generics (Generic)
import Hanmoto.Administration.Api (AdministrationRoutes)
import Hanmoto.Api.Publication (ManagementRoutes)
import Hanmoto.Events.Api (EventRoutes)
import Hanmoto.Indexing.Api (IndexingRoutes)
import Hanmoto.Session.Api (SessionRoutes)
import Servant.API (NamedRoutes, (:>))
import Servant.API.Generic ((:-))
import Servant.Health

data ServiceApi mode = ServiceApi
  { health :: mode :- "health" :> NamedRoutes HealthApi,
    management :: mode :- "v1" :> "publications" :> NamedRoutes ManagementRoutes,
    session :: mode :- "v1" :> "session" :> NamedRoutes SessionRoutes,
    administration :: mode :- "v1" :> "admin" :> NamedRoutes AdministrationRoutes,
    indexing :: mode :- "v1" :> "associations" :> NamedRoutes IndexingRoutes,
    events :: mode :- "v1" :> "events" :> NamedRoutes EventRoutes
  }
  deriving stock (Generic)
