module Hanmoto.Api (ServiceApi (..), module Servant.Health) where

import Data.Text (Text)
import GHC.Generics (Generic)
import Hanmoto.Administration.Api (AdministrationRoutes)
import Hanmoto.Api.Page (Paged)
import Hanmoto.Api.Publication (Credentials, ManagementRoutes, PublicationShareView, ShareStatusFilter)
import Hanmoto.Collection.Api (CollectionsRoutes)
import Hanmoto.Events.Api (EventRoutes)
import Hanmoto.Indexing.Api (IndexingRoutes)
import Hanmoto.Session.Api (SessionRoutes)
import Relay.Pagination.Servant (RelayPage)
import Servant.API (Lenient, NamedRoutes, Optional, QueryParam', StdMethod (GET), (:>))
import Servant.API.Generic ((:-))
import Servant.Health

data ServiceApi mode = ServiceApi
  { health :: mode :- "health" :> NamedRoutes HealthApi,
    collections :: mode :- "v1" :> "collections" :> NamedRoutes CollectionsRoutes,
    management :: mode :- "v1" :> "publications" :> NamedRoutes ManagementRoutes,
    shares ::
      mode
        :- "v1"
          :> "shares"
          :> Credentials
               ( RelayPage 20 100
                   :> QueryParam' '[Optional, Lenient] "creator" Text
                   :> QueryParam' '[Optional, Lenient] "status" ShareStatusFilter
                   :> Paged 'GET "Share links created by the caller" PublicationShareView
               ),
    session :: mode :- "v1" :> "session" :> NamedRoutes SessionRoutes,
    administration :: mode :- "v1" :> "admin" :> NamedRoutes AdministrationRoutes,
    indexing :: mode :- "v1" :> "associations" :> NamedRoutes IndexingRoutes,
    events :: mode :- "v1" :> "events" :> NamedRoutes EventRoutes
  }
  deriving stock (Generic)
