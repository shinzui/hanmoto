module Hanmoto.Administration.Handler (administrationServer) where

import Data.Text qualified as Text
import Hanmoto.Administration.Api
import Hanmoto.Api.Page (invalidFilter)
import Hanmoto.Api.Publication qualified as Publication
import Hanmoto.Publication.Catalog qualified as Catalog
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management
  ( Management (authority),
    authorize,
    parseFilter,
    provider,
    publicationSummary,
    readPage,
    routePage,
    subjectText,
  )
import Servant.API (toUrlPiece)
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT)

administrationServer :: Maybe Management -> AdministrationRoutes (AsServerT Handler)
administrationServer settings =
  AdministrationRoutes
    { publications = \bearer proof page status owner query ->
        routePage settings bearer proof $ \environment caller -> do
          authorize environment True caller Auth.Administer Auth.DeploymentPolicy
          case filters status owner query of
            Left rejected -> pure (Left rejected)
            Right selection ->
              readPage environment page (summary environment) (Catalog.listCatalog selection page),
      administrators = \bearer proof page ->
        routePage settings bearer proof $ \environment caller -> do
          authorize environment True caller Auth.Administer Auth.DeploymentPolicy
          listed <- provider (environment.authority.readAdministrators page)
          pure (fmap (fmap administrator) listed)
    }
  where
    filters status owner query =
      Catalog.CatalogFilter Nothing
        <$> (fmap toUrlPiece <$> parseFilter "status" status)
        <*> (parseFilter "owner" owner >>= traverse (validateText "owner"))
        <*> (parseFilter "q" query >>= traverse (validateText "q"))
    validateText parameter value
      | Text.any (== '\NUL') value = Left (invalidFilter parameter "The filter contains a null character")
      | otherwise = Right value

administrator :: Auth.Subject -> AdministratorView
administrator subject =
  AdministratorView (subjectText subject) $
    case subject of
      Auth.TeamMembers _ -> "team"
      _ -> "person"

summary :: Management -> Catalog.CatalogRow -> AdminPublicationSummary
summary environment row =
  let userView = publicationSummary environment row
   in AdminPublicationSummary
        row.publication
        row.title
        row.description
        row.status
        row.owner
        row.createdAt
        row.updatedAt
        userView.current
        row.revisionCount
