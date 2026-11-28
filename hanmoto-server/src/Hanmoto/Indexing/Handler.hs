-- | Serve the association feed and resolver to an indexer such as Mori.
--
-- Both routes need a fresh @can_index@ decision on the deployment policy. The
-- indexer relation grants nothing on any publication, so the same principal
-- cannot read titles, history or grants, or change anything.
module Hanmoto.Indexing.Handler (indexingServer) where

import Control.Monad (when)
import Control.Monad.Except (throwError)
import Data.Int (Int64)
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Indexing.Api
import Hanmoto.Publication.Association qualified as Association
import Hanmoto.Publication.Identity (revisionIdText)
import Hanmoto.Publication.Revision qualified as Domain
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management
  ( Management (viewerBase),
    authorize,
    db,
    failed,
    readPage,
    route,
    routePage,
    viewerUrlFor,
  )
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT)

indexingServer :: Maybe Management -> IndexingRoutes (AsServerT Handler)
indexingServer settings =
  IndexingRoutes
    { changes = \bearer proof page ->
        routePage settings bearer proof $ \environment caller -> do
          authorize environment True caller Auth.Index Auth.DeploymentPolicy
          readPage environment page (entry environment) (Association.readChangePage page),
      resolve = \bearer proof project slug pinned ->
        route settings bearer proof $ \environment caller -> do
          authorize environment True caller Auth.Index Auth.DeploymentPolicy
          when (maybe False (<= 0) pinned) $
            throwError (failed Problems.revisionNumber "A revision number must be positive")
          case Domain.projectAssociation project slug of
            Nothing -> pure unknown
            Just association -> do
              found <- db environment (Association.readAssociated association)
              pure $ case found of
                Nothing -> unknown
                Just (publication, state) -> resolution environment publication state pinned
    }
  where
    unknown = AssociationResolution Unknown Nothing Nothing Nothing Nothing Nothing Nothing

resolution :: Management -> Text -> Domain.PublicationState -> Maybe Int64 -> AssociationResolution
resolution environment publication state pinned =
  case Association.selectRevision state pinned of
    Association.Resolved record ->
      AssociationResolution
        Resolved
        (Just publication)
        (Just (revisionIdText record.revisionId))
        (Just record.sequence)
        (Just (state.current == Just record.revisionId))
        (Just (Association.lifecycleText state.status))
        (Just (viewerUrlFor environment publication record.revisionId))
    Association.WithdrawnPin record ->
      AssociationResolution
        Withdrawn
        (Just publication)
        (Just (revisionIdText record.revisionId))
        (Just record.sequence)
        (Just False)
        (Just (Association.lifecycleText state.status))
        Nothing
    Association.NoRevision ->
      AssociationResolution Unknown (Just publication) Nothing Nothing Nothing (Just (Association.lifecycleText state.status)) Nothing

entry :: Management -> Association.ChangeRow -> AssociationEntry
entry environment row =
  AssociationEntry
    { publication = row.publication,
      state = case row.state of
        "associated" -> Associated
        "dissociated" -> Dissociated
        _ -> Erased,
      project = row.project,
      slug = row.slug,
      moriUri = (\association -> Domain.publicationMoriUri association Nothing) <$> (Domain.ProjectAssociation <$> row.project <*> row.slug),
      lifecycle = row.lifecycle,
      currentRevision = row.currentRevision,
      currentSequence = row.currentSequence,
      viewerUrl = currentUrl <$ row.currentRevision,
      recordedAt = row.recordedAt
    }
  where
    currentUrl = Text.dropWhileEnd (== '/') environment.viewerBase <> "/publications/" <> row.publication
