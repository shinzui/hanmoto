module Hanmoto.Administration.Handler (administrationServer) where

import Control.Monad (unless, when)
import Control.Monad.Except (throwError)
import Control.Monad.IO.Class (liftIO)
import Data.KindID qualified as KindID
import Data.List (nub)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import Hanmoto.Administration.Api
import Hanmoto.Api.Page (invalidFilter)
import Hanmoto.Api.Publication qualified as Publication
import Hanmoto.Api.Publication.Access (ShareStatusFilter (AnyShareStatus))
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Publication.Catalog qualified as Catalog
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.Management
  ( Management (authority),
    Operation,
    authorize,
    failed,
    parseFilter,
    provider,
    publicationSummary,
    readPage,
    route,
    routePage,
    shareListingTime,
    subjectText,
  )
import Hanmoto.Server.ShareStore qualified as Shares
import Servant.API (toUrlPiece)
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT)
import System.IO (stderr)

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
          pure (fmap (fmap administrator) listed),
      enroll = \bearer proof request ->
        route settings bearer proof $ \environment caller -> do
          requireEnrollment environment caller
          enrollPeople environment caller request.subjects,
      memberAccess = \member bearer proof ->
        route settings bearer proof $ \environment caller -> do
          requireEnrollment environment caller
          unless (isPerson member) $
            throwError (failed Problems.member "Give a person's Shomei ID, which starts with user_")
          found <- provider (environment.authority.readMemberAccess [Auth.PersonSubject member])
          case found of
            [held] -> pure (MemberAccessView member held.access held.direct held.viaTeam)
            _ -> provider (pure (Left Auth.AuthorityUnavailable))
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

-- | This must stay a single check that runs before any access is read. It is the
-- only request in the member routes that fails when En has not loaded a schema
-- with @can_enroll@; the batch behind 'Auth.readMemberAccess' would report
-- denials there.
requireEnrollment :: Management -> Auth.VerifiedCaller -> Operation ()
requireEnrollment environment caller = do
  decided <- liftIO (Auth.requirePermission environment.authority True caller Auth.Enroll Auth.DeploymentPolicy)
  case decided of
    Left Auth.Denied ->
      throwError (failed Problems.permissionDenied "Enrolling and checking members needs the enroller or administrator relation on this deployment")
    other -> provider (pure other)

enrollPeople :: Management -> Auth.VerifiedCaller -> [Text] -> Operation EnrollmentResult
enrollPeople environment caller requested = do
  -- Each person costs three pairs in one En batch, whose default limit is 1000.
  when (null requested || length requested > 100) $
    throwError (failed Problems.member "Supply from 1 to 100 member IDs")
  let entries = nub requested
      people = filter isPerson entries
  held <- provider (environment.authority.readMemberAccess (map Auth.PersonSubject people))
  let direct = Map.fromList (zip people (map (.direct) held))
      missing = [person | person <- people, Map.lookup person direct == Just False]
  unless (null missing) $ do
    provider (environment.authority.enrollMembers (map Auth.PersonSubject missing))
    liftIO . TextIO.hPutStrLn stderr $
      subjectText (Auth.callerPrincipal caller).subject <> " enrolled deployment members: " <> Text.intercalate ", " missing
  pure . EnrollmentResult $
    [ EnrollmentEntry entry $ case Map.lookup entry direct of
        Just True -> AlreadyMember
        Just False -> Enrolled
        Nothing -> InvalidSubject
    | entry <- entries
    ]

isPerson :: Text -> Bool
isPerson = either (const False) (const True) . KindID.parseText @"user"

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
