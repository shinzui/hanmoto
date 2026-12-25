module Hanmoto.Administration.Handler (administrationServer) where

import Control.Monad.IO.Class (liftIO)
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text qualified as Text
import Hanmoto.Administration.Api
import Hanmoto.Api.Page (invalidFilter)
import Hanmoto.Api.Publication qualified as Publication
import Hanmoto.Api.Publication.Access (ShareStatusFilter (AnyShareStatus))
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
    shareListingTime,
    subjectText,
  )
import Hanmoto.Server.ShareStore qualified as Shares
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
      shares = \bearer proof page status owner publication audience ->
        routePage settings bearer proof $ \environment caller -> do
          authorize environment True caller Auth.Administer Auth.DeploymentPolicy
          case shareFilters status owner publication audience of
            Left rejected -> pure (Left rejected)
            Right (selected, ownedBy, publicationId, visibleTo) -> do
              now <- liftIO (shareListingTime environment)
              readPage environment page id $
                Shares.listAdminShares ownedBy publicationId visibleTo now selected page,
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
        <*> pure Nothing
    shareFilters status owner publication audience =
      (,,,)
        <$> (fromMaybe AnyShareStatus <$> parseFilter "status" status)
        <*> (parseFilter "owner" owner >>= traverse (validateText "owner"))
        <*> (parseFilter "publication" publication >>= traverse (validateText "publication"))
        <*> parseFilter "audience" audience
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
  let userView = publicationSummary environment (Set.fromList (maybe [] pure row.collection)) row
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
        userView.collection
