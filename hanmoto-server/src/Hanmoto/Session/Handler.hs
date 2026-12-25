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
              Auth.Agent accountable -> ("agent", subjectText <$> Auth.agentOwnerSubject accountable)
        provider (Auth.verifyCallerProof environment.authority caller)
        let capabilities = [(Auth.Create, "create_publication"), (Auth.Create, "create_collection"), (Auth.Administer, "administer")]
        decisions <- provider (environment.authority.checkMany principal [(permission, Auth.DeploymentPolicy) | (permission, _) <- capabilities])
        pure (SessionView (subjectText principal.subject) kind owner [name | ((_, name), True) <- zip capabilities decisions])
    }
