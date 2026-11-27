module Hanmoto.Session.Handler (sessionServer) where

import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management (Management (authority), provider, route, subjectText)
import Hanmoto.Session.Api (SessionRoutes (..), SessionView (..))
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT)

sessionServer :: Maybe Management -> SessionRoutes (AsServerT Handler)
sessionServer settings =
  SessionRoutes
    { current = \bearer proof -> route settings bearer proof $ \environment caller -> do
        let principal = Auth.callerPrincipal caller
            (kind, owner) = case principal.kind of
              Auth.Person -> ("person", Nothing)
              Auth.Agent accountable -> ("agent", subjectText <$> accountable)
        provider (Auth.verifyCallerProof environment.authority caller)
        decisions <- provider (environment.authority.checkMany principal [(Auth.Create, Auth.DeploymentPolicy)])
        pure (SessionView (subjectText principal.subject) kind owner ["create_publication" | or decisions])
    }
