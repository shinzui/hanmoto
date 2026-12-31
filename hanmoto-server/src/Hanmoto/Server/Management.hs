module Hanmoto.Server.Management
  ( Management (..),
    AssociationLookup (..),
    storedAssociation,
    ViewGrantConfig (..),
    ShareConfig (..),
    GuestView (..),
    redeemShare,
    DatabaseEffects,
    Operation,
    actor,
    roleAssignment,
    managementServer,
    recoverMembershipIntents,
    creatorShares,
    shareListingTime,
    authorizedRevision,
    route,
    routePage,
    authorize,
    provider,
    db,
    subjectText,
    publicationSummary,
    parseFilter,
    readPage,
    viewerUrlFor,
    failed,
  )
where

import Control.Monad (forM, forM_, unless, void, when)
import Control.Monad.Except (ExceptT (..), runExceptT, throwError, withExceptT)
import Control.Monad.IO.Class (liftIO)
import Crypto.Random (getRandomBytes)
import Data.Aeson (ToJSON, encode, object, withObject, (.:?))
import Data.Aeson qualified as Json
import Data.Aeson.Types (parseEither)
import Data.ByteString qualified as Bytes
import Data.ByteString.Base64.URL qualified as Base64
import Data.ByteString.Lazy qualified as Lazy
import Data.Foldable (toList)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Int (Int64)
import Data.KindID qualified as KindID
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, isNothing, mapMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Time (UTCTime, addUTCTime, diffUTCTime, getCurrentTime)
import Effectful (Eff, IOE)
import Effectful.Error.Static (Error)
import Hanmoto.Api.Page (PageOutcome (..), cursorRejected, fromOutcome, invalidFilter)
import Hanmoto.Api.Publication
import Hanmoto.Api.Result (Outcome (..), Problem (actualCurrent), ProblemSpec)
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Collection.Store qualified as Collections
import Hanmoto.Publication.Activity qualified as Activity
import Hanmoto.Publication.Analytics (PolicyReaderToken)
import Hanmoto.Publication.Catalog qualified as Catalog
import Hanmoto.Publication.Grant qualified as Grant
import Hanmoto.Publication.Identity
import Hanmoto.Publication.Manifest qualified as Manifest
import Hanmoto.Publication.Revision qualified as Domain
import Hanmoto.Publication.Storage qualified as Storage
import Hanmoto.Publication.Storage.Publish qualified as Storage
import Hanmoto.Publication.Storage.SignedUpload qualified as Storage
import Hanmoto.Publication.Storage.TextMap qualified as TextMap
import Hanmoto.Publication.Store qualified as Store
import Hanmoto.Publication.Thumbnail (maxThumbnailBytes, validLegacyThumbnail, validThumbnail)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.CollectionJournal qualified as CJ
import Hanmoto.Server.Mori (MoriProjects (..), ProjectResolution (..))
import Hanmoto.Server.PolicyLinks qualified as PolicyLinks
import Hanmoto.Server.RoleJournal qualified as Roles
import Hanmoto.Server.ShareStore qualified as Shares
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Effect.Resource (KirokuStoreResource)
import Kiroku.Store.Error (StoreError (..))
import Kiroku.Store.Transaction (runTransaction)
import Relay.Pagination (Connection, CursorError, PageRequest)
import Relay.Pagination.Servant (RelayPageError)
import Servant.API (SourceIO)
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT)
import Servant.Types.SourceT (SourceT (..), StepT (..))
import System.IO (hPutStrLn, stderr)

type DatabaseEffects = '[Store, Error StoreError, KirokuStoreResource, IOE]

data Management = Management
  { authority :: !Auth.Authority,
    publisher :: !Storage.Publisher,
    database :: forall a. Eff DatabaseEffects a -> IO (Either StoreError a),
    viewerBase :: !Text,
    directUpload :: !(Maybe (Storage.UploadId -> Manifest.ManifestFile -> IO (Either Storage.SigningFailure Storage.SignedUpload))),
    viewGrants :: !(Maybe ViewGrantConfig),
    shareLinks :: !(Maybe ShareConfig),
    publicationAssociation :: !(PublicationId -> IO AssociationLookup),
    allowedOrigins :: ![Text],
    -- | Normalizes a project reference when a publication is associated.
    moriProjects :: !MoriProjects,
    analyticsReader :: !(Maybe PolicyReaderToken)
  }

-- The owner supplies the unpinned, normalized Mori reference for this publication.
data AssociationLookup = AssociationUnavailable | AssociationMissing | Associated !Text

-- | Answer the discussion lookup from the association projection.
storedAssociation :: (forall a. Eff DatabaseEffects a -> IO (Either StoreError a)) -> PublicationId -> IO AssociationLookup
storedAssociation database publication = do
  found <- database (Store.readAssociation publication)
  pure $ case found of
    Left _ -> AssociationUnavailable
    Right Nothing -> AssociationMissing
    Right (Just association) -> Associated (Domain.publicationMoriUri association Nothing)

data ViewGrantConfig = ViewGrantConfig
  { -- Read per grant, so a rotated key set takes effect without a restart.
    signer :: !(IO Grant.GrantSigner),
    domain :: !Grant.ContentDomain,
    lifetime :: !Int,
    clock :: !(IO UTCTime)
  }

data ShareConfig = ShareConfig
  { base :: !Text,
    host :: !Bytes.ByteString,
    defaultSeconds :: !Int,
    maxSeconds :: !Int
  }

data GuestView = GuestView
  { title :: !Text,
    sequence :: !Int64,
    contentUrl :: !Text,
    contentOrigin :: !Text,
    lifetime :: !Int
  }

data Failure
  = Failed !ProblemSpec !Text
  | Unauthorized
  | PermissionDenied
  | MissingOwner
  | Hidden
  | StaleCurrent !(Maybe RevisionId)

type Operation a = ExceptT Failure IO a

managementServer :: Maybe Management -> ManagementRoutes (AsServerT Handler)
managementServer settings =
  ManagementRoutes
    { list = \bearer proof page status relation query collection ->
        routePage settings bearer proof $ \environment caller -> listPublications environment caller page status relation query collection,
      publication = \publication -> publicationServer settings publication
    }

creatorShares :: Maybe Management -> Maybe Text -> Maybe Text -> PageRequest -> Maybe (Either Text Text) -> Maybe (Either Text ShareStatusFilter) -> Handler (PageOutcome PublicationShareView)
creatorShares settings bearer proof page creator status =
  routePage settings bearer proof $ \environment caller -> do
    unless (fromMaybe (Right "me") creator == Right "me") (throwError PermissionDenied)
    case parseFilter "status" status of
      Left rejected -> pure (Left rejected)
      Right selected -> do
        allowed <- provider (Auth.visiblePublicationsWith environment.authority caller Auth.ShareInternal)
        now <- liftIO (shareListingTime environment)
        readPage environment page id $
          Shares.listCreatorShares (subjectText (Auth.callerPrincipal caller).subject) (Set.toList allowed) now (fromMaybe AnyShareStatus selected) page

shareListingTime :: Management -> IO UTCTime
shareListingTime environment = maybe getCurrentTime (.clock) environment.viewGrants

publicationServer :: Maybe Management -> Text -> PublicationRoutes (AsServerT Handler)
publicationServer settings raw =
  PublicationRoutes
    { create = write Auth.Create Auth.NewPublication $ \environment caller publication key draft ->
        createPublication environment caller publication key draft,
      detail = readRoute Auth.View publicationDetail,
      analytics = \bearer proof rawKey request ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          withRoleFence environment publication $ do
            authorize environment True caller Auth.Manage (Auth.ExistingPublication publication)
            key <- parseOperationKey rawKey
            administrative <- inheritedAuthority environment caller publication [Auth.Manage]
            PublicationAnalytics
              <$> (db environment (Store.setAnalytics administrative publication (actor caller) key request.analyticsEnabled) >>= liftEither domainFailure),
      retitle = write Auth.Manage Auth.ExistingPublication $ \environment caller publication key draft -> do
        when (isJust draft.collection) (throwError (Failed Problems.badRequest "Use the collection route to change membership"))
        mutate environment caller publication key (Domain.RetitlePublication (metadata draft)),
      prepare = write Auth.Publish Auth.ExistingPublication prepare,
      upload = \uploadId digest ->
        write Auth.Publish Auth.ExistingPublication $ \environment caller publication key source ->
          uploadFile environment caller publication key uploadId digest source,
      publish = write Auth.Publish Auth.ExistingPublication publish,
      current = revisionRoute Store.Current,
      setCurrent = write Auth.Manage Auth.ExistingPublication $ \environment caller publication key request -> do
        revision <- parseRevision request.revision
        expected <- precondition request.expectedCurrent
        mutate environment caller publication key (Domain.SetCurrentRevision revision expected),
      history = \bearer proof page includeWithdrawn ->
        routePage settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          authorize environment False caller Auth.ViewHistory (Auth.ExistingPublication publication)
          _ <- publicationState environment publication
          listRevisions environment publication page includeWithdrawn,
      revision = \identifier bearer proof ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          selected <- Store.ById <$> parseRevision identifier
          authorizedRevision environment caller publication selected >>= revisionView environment publication,
      thumbnail = \identifier bearer proof validators ->
        fmap ThumbnailOutcome $ route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          revision <- parseRevision identifier
          revisionThumbnail environment caller publication revision validators,
      viewGrant = \identifier bearer proof ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          revision <- parseRevision identifier
          issueViewGrant environment caller publication revision,
      discussionSource = \bearer proof reference number digest ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          (state, details, revision, canonical) <- discussionRevision environment caller publication reference number digest
          pure $
            DiscussionSource
              { canonicalRef = reference,
                title = details.title,
                revision = discussionRevisionToken revision,
                revisionId = revisionIdText revision.revisionId,
                isCurrent = state.current == Just revision.revisionId,
                contentFormat = "text/html",
                canonicalTextVersion = discussionTextVersion,
                canonicalText = canonical.text,
                selectorCapabilities = ["text_position", "text_quote", "whole_document"],
                deepLink = viewerUrl environment publication revision.revisionId
              },
      validatePassage = \bearer proof reference body ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          request <- liftEither (const malformedSelector) body
          validateDiscussionPassage environment caller publication reference request,
      resolvePassage = \bearer proof reference body ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          original <- liftEither (const malformedSelector) body
          resolveDiscussionPassage environment caller publication reference original,
      listRoles = \role bearer proof page ->
        pageRead Auth.Manage bearer proof $ \environment publication -> do
          requested <- either (const (throwError Hidden)) pure role
          let relation = case requested of
                OwnerRole -> Auth.Owner
                ManagerRole -> Auth.Manager
                EditorRole -> Auth.Editor
                CommenterRole -> Auth.Commenter
                ViewerRole -> Auth.Viewer
          fmap (fmap (fmap (roleAssignment requested))) $
            provider (environment.authority.readRoles publication relation page),
      listShares = \bearer proof page status ->
        pageRead Auth.ShareInternal bearer proof $ \environment publication ->
          case parseFilter "status" status of
            Left rejected -> pure (Left rejected)
            Right parsed -> do
              now <- liftIO (shareListingTime environment)
              readPage environment page id (Shares.listShares (KindID.toText publication) now (fromMaybe AnyShareStatus parsed) page),
      activity = \bearer proof page kinds ->
        routePage settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          authorize environment False caller Auth.Manage (Auth.ExistingPublication publication)
          _ <- publicationState environment publication
          listActivity environment publication page kinds,
      listLabels = \bearer proof page ->
        pageRead Auth.View bearer proof $ \environment publication ->
          readPage environment page (\row -> LabelView row.label row.revision row.sequence) (Catalog.readLabelPage publication page),
      createShare = \bearer proof rawKey request ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          key <- maybe (throwError (Failed Problems.operationKey "A valid Idempotency-Key is required")) pure (rawKey >>= Domain.operationKey)
          createGuestShare environment caller publication key request,
      revokeShare = \identifier bearer proof ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          share <- parseIdentifier Problems.shareId (KindID.parseText @"share") identifier
          revokeGuestShare environment caller publication share,
      labelled = revisionRoute . Store.ByLabel,
      setLabel = \label ->
        write Auth.Manage Auth.ExistingPublication $ \environment caller publication key request -> do
          revision <- parseRevision request.revision
          mutate environment caller publication key (Domain.SetRevisionLabel label revision),
      withdraw = \identifier ->
        write Auth.Manage Auth.ExistingPublication $ \environment caller publication key request -> do
          revision <- parseRevision identifier
          replacement <- traverse parseRevision request.replacement
          administrative <- inheritedAuthority environment caller publication [Auth.Manage]
          outcome <- db environment (Storage.withdrawRevisionAudited administrative environment.publisher publication (actor caller) key revision request.reason replacement)
          mutationOutcome publication outcome,
      setRole = write Auth.Manage Auth.ExistingPublication configureRole,
      transfer = write Auth.Erase Auth.ExistingPublication transferOwner,
      archive = lifecycle Auth.Manage Domain.ArchivePublication,
      restore = lifecycle Auth.Manage Domain.RestorePublication,
      placeInCollection = \bearer proof rawKey request -> route settings bearer proof $ \env caller -> do
        p <- parsePublication raw
        key <- parseOperationKey rawKey
        target <- parseCollection request.collection
        changeMembership env caller p key (Just target),
      leaveCollection = \bearer proof rawKey -> route settings bearer proof $ \env caller -> do
        p <- parsePublication raw
        key <- parseOperationKey rawKey
        changeMembership env caller p key Nothing,
      inheritedRoles = \role bearer proof page -> routePage settings bearer proof $ \env caller -> do
        p <- parsePublication raw
        let check = authorize env True caller Auth.Manage (Auth.ExistingPublication p)
        check
        source <- currentMembership env p
        withMembershipFences env p [source] $ do
          check
          stable <- currentMembership env p
          pending <- db env (Roles.pendingRoleIntent p)
          deleting <- anyMDeleting env [source]
          when (source /= stable || isJust (pending >>= Roles.membershipChange) || deleting) membershipBusy
          (state, _) <- publicationState env p
          unless (state.status == Domain.Active) (throwError Hidden)
          requested <- either (const (throwError Hidden)) pure role
          c <- maybe collectionMissing pure source
          let relation = case requested of
                OwnerRole -> Auth.Owner
                ManagerRole -> Auth.Manager
                EditorRole -> Auth.Editor
                CommenterRole -> Auth.Commenter
                ViewerRole -> Auth.Viewer
          fmap (fmap (fmap (roleAssignment requested))) $ provider (env.authority.readCollectionRoles c relation page),
      erase = \bearer proof rawKey ->
        write
          Auth.Erase
          Auth.ExistingPublication
          ( \environment caller publication key () ->
              withStableMembership environment publication Nothing $ \source -> do
                pending <- db environment (Roles.pendingRoleIntent publication)
                when (isJust (pending >>= Roles.membershipChange)) membershipBusy
                guardDeletion environment [source]
                authorize environment True caller Auth.Erase (Auth.ExistingPublication publication)
                administrative <- inheritedAuthority environment caller publication [Auth.Erase]
                outcome <- db environment (Storage.erasePublicationAudited administrative environment.publisher publication (actor caller) key)
                result <- mutationOutcome publication outcome
                unlinkErased environment publication
                pure result
          )
          bearer
          proof
          rawKey
          (),
      associate = \bearer proof rawKey request ->
        route settings bearer proof $ \environment caller -> do
          publication <- parsePublication raw
          key <- maybe (throwError (Failed Problems.idempotencyKey "An Idempotency-Key of 1 to 256 characters is required")) pure (rawKey >>= Domain.operationKey)
          (association, changed) <- associatePublication environment caller publication key request
          pure (AssociationResult (KindID.toText publication) (Just (associationView association)) changed),
      dissociate = \bearer proof rawKey ->
        write Auth.Manage Auth.ExistingPublication dissociatePublication bearer proof rawKey ()
    }
  where
    write :: Auth.Permission -> (PublicationId -> Auth.Resource) -> (Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> input -> Operation result) -> Maybe Text -> Maybe Text -> Maybe Text -> input -> Handler (Outcome result)
    write permission resource command bearer proof rawKey payload =
      route settings bearer proof $ \environment caller -> do
        publication <- parsePublication raw
        authorize environment True caller permission (resource publication)
        key <- parseOperationKey rawKey
        command environment caller publication key payload

    parseOperationKey rawKey =
      maybe (throwError (Failed Problems.idempotencyKey "An Idempotency-Key of 1 to 256 characters is required")) pure (rawKey >>= Domain.operationKey)

    readRoute :: Auth.Permission -> (Management -> Auth.VerifiedCaller -> PublicationId -> Operation result) -> Maybe Text -> Maybe Text -> Handler (Outcome result)
    readRoute permission query bearer proof =
      route settings bearer proof $ \environment caller -> do
        publication <- parsePublication raw
        authorize environment False caller permission (Auth.ExistingPublication publication)
        query environment caller publication

    pageRead :: Auth.Permission -> Maybe Text -> Maybe Text -> (Management -> PublicationId -> Operation (Either RelayPageError (Connection a))) -> Handler (PageOutcome a)
    pageRead permission bearer proof query =
      routePage settings bearer proof $ \environment caller -> do
        publication <- parsePublication raw
        authorize environment False caller permission (Auth.ExistingPublication publication)
        (state, _) <- publicationState environment publication
        unless (state.status == Domain.Active) (throwError Hidden)
        query environment publication

    revisionRoute selector bearer proof =
      route settings bearer proof $ \environment caller -> do
        publication <- parsePublication raw
        authorizedRevision environment caller publication selector >>= revisionView environment publication

    lifecycle permission mutation bearer proof rawKey =
      write
        permission
        Auth.ExistingPublication
        (\environment caller publication key () -> mutate environment caller publication key mutation)
        bearer
        proof
        rawKey
        ()

route ::
  Maybe Management ->
  Maybe Text ->
  Maybe Text ->
  (Management -> Auth.VerifiedCaller -> Operation a) ->
  Handler (Outcome a)
route settings bearer proof operation =
  either failureResponse Success <$> runRoute settings bearer proof operation

routePage ::
  Maybe Management ->
  Maybe Text ->
  Maybe Text ->
  (Management -> Auth.VerifiedCaller -> Operation (Either RelayPageError (Connection a))) ->
  Handler (PageOutcome a)
routePage settings bearer proof operation =
  either (fromOutcome . failureResponse) (either PageInvalid PageOk) <$> runRoute settings bearer proof operation

runRoute ::
  Maybe Management ->
  Maybe Text ->
  Maybe Text ->
  (Management -> Auth.VerifiedCaller -> Operation a) ->
  Handler (Either Failure a)
runRoute settings bearer proof operation = liftIO $ runExceptT $ do
  let authority = maybe Auth.unavailableAuthority (.authority) settings
  caller <- provider (Auth.authenticateCaller authority bearer proof)
  environment <- maybe (throwError (dependencyDown Problems.authorizationUnavailable "authorization")) pure settings
  operation environment caller

authorize :: Management -> Bool -> Auth.VerifiedCaller -> Auth.Permission -> Auth.Resource -> Operation ()
authorize environment fresh caller permission resource =
  provider (Auth.requirePermission environment.authority fresh caller permission resource)

inheritedAuthority :: Management -> Auth.VerifiedCaller -> PublicationId -> [Auth.Permission] -> Operation Bool
inheritedAuthority environment caller publication permissions =
  any not <$> traverse direct permissions
  where
    direct permission = provider (environment.authority.holdsDirectly (Auth.callerPrincipal caller) permission publication)

provider :: IO (Either Auth.AuthorityFailure a) -> Operation a
provider action = ExceptT $ fmap (either (Left . providerFailure) Right) action

providerFailure :: Auth.AuthorityFailure -> Failure
providerFailure = \case
  Auth.InvalidCredentials -> Unauthorized
  Auth.Denied -> PermissionDenied
  Auth.AccountableOwnerMissing -> MissingOwner
  Auth.AuthorityUnavailable -> dependencyDown Problems.authorizationUnavailable "authorization"

-- Check authorization before loading a title or revision. Current and labelled
-- revisions are eligible with View. Every other revision needs ViewHistory.
authorizedRevision :: Management -> Auth.VerifiedCaller -> PublicationId -> Store.RevisionSelector -> Operation Domain.RevisionRecord
authorizedRevision = resolveAuthorizedRevision False

resolveAuthorizedRevision :: Bool -> Management -> Auth.VerifiedCaller -> PublicationId -> Store.RevisionSelector -> Operation Domain.RevisionRecord
resolveAuthorizedRevision fresh environment caller publication selector =
  fst <$> resolveAuthorizedRevisionWithPermissions fresh environment caller publication selector

resolveAuthorizedRevisionWithPermissions :: Bool -> Management -> Auth.VerifiedCaller -> PublicationId -> Store.RevisionSelector -> Operation (Domain.RevisionRecord, [Auth.Permission])
resolveAuthorizedRevisionWithPermissions fresh environment caller publication selector = do
  authorize environment fresh caller Auth.View target
  (state, _) <- publicationState environment publication
  unless (state.status == Domain.Active) (throwError Hidden)
  revision <- db environment (Store.resolveRevision publication selector) >>= maybe (throwError Hidden) pure
  when (revision.withdrawnAt /= Nothing) (throwError Hidden)
  extra <- authorizeRevisionHistory environment fresh caller publication state revision
  pure (revision, Auth.View : extra)
  where
    target = Auth.ExistingPublication publication

authorizeRevisionHistory :: Management -> Bool -> Auth.VerifiedCaller -> PublicationId -> Domain.PublicationState -> Domain.RevisionRecord -> Operation [Auth.Permission]
authorizeRevisionHistory environment fresh caller publication state revision
  | state.current == Just revision.revisionId || revision.revisionId `elem` Map.elems state.labels = pure []
  | otherwise = [Auth.ViewHistory] <$ authorize environment fresh caller Auth.ViewHistory (Auth.ExistingPublication publication)

discussionRevision ::
  Management ->
  Auth.VerifiedCaller ->
  PublicationId ->
  Text ->
  Maybe Int64 ->
  Maybe Text ->
  Operation (Domain.PublicationState, Domain.PublicationMetadata, Domain.RevisionRecord, TextMap.CanonicalText)
discussionRevision environment caller publication reference number digest = do
  hideDenied (authorize environment True caller Auth.View target)
  lookupResult <- liftIO (environment.publicationAssociation publication)
  case lookupResult of
    AssociationUnavailable -> throwError (dependencyDown Problems.referenceUnavailable "reference")
    Associated canonical | canonical == reference -> pure ()
    _ -> throwError unresolved
  (state, stored) <- hideDenied (publicationState environment publication)
  unless (state.status == Domain.Active) (throwError unresolved)
  selected <- case number of
    Nothing -> pure (state.current >>= Domain.lookupRevision state)
    Just value -> do
      when (value <= 0) (throwError (Failed Problems.revisionNumber "A revision number must be positive"))
      pure (find ((== value) . (.sequence)) (Map.elems state.revisions))
  revision <- case selected of
    Just record -> pure record
    Nothing -> do
      when (number /= Nothing) (hideDenied (authorize environment True caller Auth.ViewHistory target))
      throwError revisionUnavailable
  _ <- hideDenied (authorizeRevisionHistory environment True caller publication state revision)
  when (revision.withdrawnAt /= Nothing) $
    throwError (Failed Problems.revisionWithdrawn "The requested revision was withdrawn")
  when (maybe False (/= (discussionRevisionToken revision).token) digest) $
    throwError (Failed Problems.revisionDigestMismatch "The manifest digest does not match the requested revision")
  details <- maybe (throwError unresolved) pure stored
  canonical <- db environment (Storage.readCanonicalText publication revision.revisionId) >>= maybe (throwError revisionUnavailable) pure
  pure (state, details, revision, canonical)
  where
    target = Auth.ExistingPublication publication
    unresolved = Failed Problems.referenceUnresolved "The publication reference is unavailable"
    revisionUnavailable = Failed Problems.revisionUnavailable "The requested revision is unavailable"
    hideDenied = withExceptT $ \case
      PermissionDenied -> unresolved
      Hidden -> unresolved
      failure -> failure

discussionRevisionToken :: Domain.RevisionRecord -> DiscussionRevision
discussionRevisionToken revision = DiscussionRevision revision.sequence ("sha256:" <> revision.digest)

discussionTextVersion :: Text
discussionTextVersion = "hanmoto-canonical-text/1"

validateDiscussionPassage :: Management -> Auth.VerifiedCaller -> PublicationId -> Text -> PassageCapture -> Operation ValidatedPassage
validateDiscussionPassage environment caller publication reference request = do
  let captured = request.revision
  checkPassage captured request.selector
  (_, details, revision, canonical) <-
    withExceptT captureFailure $
      discussionRevision environment caller publication reference (Just captured.number) (Just captured.token)
  unless (passageMatches canonical request.selector) (throwError passageMismatch)
  pure (ValidatedPassage reference (discussionRevisionToken revision) request.selector (passageSnapshot details.title request.selector))
  where
    captureFailure (Failed spec _)
      | spec == Problems.revisionDigestMismatch = passageMismatch
      | spec == Problems.revisionWithdrawn = Failed Problems.revisionUnavailable "The captured revision is unavailable"
    captureFailure failure = failure

resolveDiscussionPassage :: Management -> Auth.VerifiedCaller -> PublicationId -> Text -> ValidatedPassage -> Operation PassageResolution
resolveDiscussionPassage environment caller publication reference original = do
  (_, _, current, canonical) <- discussionRevision environment caller publication reference Nothing Nothing
  unless (original.canonicalRef == reference) (throwError passageMismatch)
  let selector = original.selector
  checkPassage original.revision selector
  unless (original.snapshot == passageSnapshot original.snapshot.title selector) (throwError passageMismatch)
  let checked = discussionRevisionToken current
      quote = selector.quote
      quoteLength = Text.length quote.exact
      positionAt start = PassagePosition start (start + quoteLength)
      result state position candidates via =
        PassageResolution original checked state position candidates via
  if checked.token == original.revision.token
    then do
      unless (passageMatches canonical selector) (throwError passageMismatch)
      pure (result Unchanged (Just selector.position) Nothing Revision)
    else pure $ case TextMap.locateQuote canonical selector.position.start quote.exact (fromMaybe "" quote.prefix) (fromMaybe "" quote.suffix) of
      TextMap.QuoteFound start -> result Unchanged (Just (positionAt start)) Nothing Quote
      TextMap.QuoteMoved start -> result Relocated (Just (positionAt start)) Nothing Quote
      TextMap.QuoteContext start -> result Relocated (Just (positionAt start)) Nothing QuoteContext
      TextMap.QuoteAmbiguous starts -> result Ambiguous Nothing (Just (map positionAt starts)) QuoteContext
      TextMap.QuoteMissing -> result Orphaned Nothing Nothing Quote

checkPassage :: DiscussionRevision -> PassageSelector -> Operation ()
checkPassage revision selector = do
  when (revision.number <= 0 || isNothing digest || selector.canonicalTextVersion /= discussionTextVersion) $
    throwError malformedSelector
  when (selector.blockId /= Nothing) $
    throwError (Failed Problems.selectorUnsupported "Publication selectors do not support block IDs")
  let position = selector.position
      quote = selector.quote
      tooLong = maybe False ((> 32) . Text.length)
  unless
    ( position.start >= 0
        && position.end > position.start
        && position.end - position.start == Text.length quote.exact
        && not (tooLong quote.prefix || tooLong quote.suffix)
    )
    (throwError passageMismatch)
  where
    digest = Text.stripPrefix "sha256:" revision.token >>= Manifest.sha256

passageMatches :: TextMap.CanonicalText -> PassageSelector -> Bool
passageMatches canonical selector =
  TextMap.matchesPassage canonical selector.position.start selector.position.end quote.exact (fromMaybe "" quote.prefix) (fromMaybe "" quote.suffix)
  where
    quote = selector.quote

passageSnapshot :: Text -> PassageSelector -> PassageSnapshot
passageSnapshot title selector =
  PassageSnapshot title quote.exact (fromMaybe "" quote.prefix) (fromMaybe "" quote.suffix)
  where
    quote = selector.quote

passageMismatch :: Failure
passageMismatch = Failed Problems.selectorRevisionMismatch "The passage does not match the captured revision"

malformedSelector :: Failure
malformedSelector = Failed Problems.selectorMalformed "The selector needs a positive revision number, manifest digest, supported text version, position and exact quote"

revisionThumbnail :: Management -> Auth.VerifiedCaller -> PublicationId -> RevisionId -> Maybe Text -> Operation ThumbnailResult
revisionThumbnail environment caller publication revision validators = do
  (_, permissions) <- resolveAuthorizedRevisionWithPermissions False environment caller publication (Store.ById revision)
  administrative <- inheritedAuthority environment caller publication permissions
  when administrative (throwError unavailable)
  stored <- db environment (Storage.readThumbnail publication revision) >>= maybe (throwError unavailable) pure
  let etag = "\"" <> Text.take 32 stored.digest <> "\""
      key = (if stored.highResolution then Storage.thumbnailKey else Storage.legacyThumbnailKey) publication revision
      validateImage = if stored.highResolution then validThumbnail else validLegacyThumbnail
      matches token =
        let candidate = Text.strip token
         in candidate == "*" || fromMaybe candidate (Text.stripPrefix "W/" candidate) == etag
      unchanged = maybe False (any matches . Text.splitOn ",") validators
  loaded <- liftIO $ Storage.withObject environment.publisher.reader key (Just stored.generation) $ \info source ->
    if info.bytes /= stored.bytes || info.bytes > maxThumbnailBytes
      then pure (Left unavailable)
      else
        if unchanged
          then pure (Right (ThumbnailNotModified etag))
          else do
            bytes <- Storage.readBounded key info.bytes source
            pure $ case Lazy.toStrict <$> bytes of
              Right image
                | fromIntegral (Bytes.length image) == info.bytes && validateImage image ->
                    Right (ThumbnailFound (ThumbnailBytes image) etag)
              _ -> Left unavailable
  case loaded of
    Left (Storage.MissingObject _) -> throwError unavailable
    Left (Storage.GenerationChanged _) -> throwError unavailable
    Left _ -> throwError (dependencyDown Problems.storageUnavailable "storage")
    Right value -> either throwError pure value
  where
    unavailable = Failed Problems.thumbnailUnavailable "The revision thumbnail is unavailable"

issueViewGrant :: Management -> Auth.VerifiedCaller -> PublicationId -> RevisionId -> Operation ViewGrant
issueViewGrant environment caller publication revision = do
  (selected, permissions) <- resolveAuthorizedRevisionWithPermissions True environment caller publication (Store.ById revision)
  administrative <- inheritedAuthority environment caller publication permissions
  config <- maybe (throwError (dependencyDown Problems.viewSigningUnavailable "view_signing")) pure environment.viewGrants
  now <- liftIO config.clock
  signer <- liftIO config.signer
  let subject = Grant.PrincipalGrant (actor caller).principal
  (token, claims) <- liftEither (const (dependencyDown Problems.viewSigningUnavailable "view_signing")) (Grant.mintGrant signer config.domain now config.lifetime publication revision subject)
  when administrative $ do
    key <- liftIO (KindID.toText <$> KindID.genKindID @"activity")
    let author = actor caller
        audit =
          Activity.ActivityRecord
            (KindID.toText publication)
            ("view:" <> key)
            now
            Activity.ViewGranted
            author.principal
            author.agentSession
            (Just (revisionIdText revision))
            (Just selected.sequence)
            True
            (object [])
    stored <- db environment (runTransaction (Activity.recordViewGrantActivity audit))
    unless stored (throwError Hidden)
  pure (ViewGrant (Grant.grantUrl token claims) (Grant.grantExpiry claims))

createGuestShare :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> ShareDraft -> Operation ShareCreated
createGuestShare environment caller publication key request = withRoleFence environment publication $ do
  let permission = case request.audience of
        Internal -> Auth.ShareInternal
        External -> Auth.ShareExternal
  authorize environment True caller permission (Auth.ExistingPublication publication)
  administrative <- inheritedAuthority environment caller publication [permission]
  config <- maybe (throwError (dependencyDown Problems.sharingUnavailable "sharing")) pure environment.shareLinks
  signer <- maybe (throwError (dependencyDown Problems.viewSigningUnavailable "view_signing")) pure environment.viewGrants
  let duration = fromMaybe config.defaultSeconds request.expiresInSeconds
  unless (duration > 0 && duration <= config.maxSeconds) $
    throwError (Failed Problems.shareExpiry "Share expiry exceeds the allowed lifetime")
  when (maybe False ((> 2_000) . Text.length) request.note) $
    throwError (Failed Problems.shareNote "The note exceeds 2000 characters")
  when (request.followCurrent && not (isNothing request.revision)) $
    throwError (Failed Problems.shareScope "Choose a pinned revision or follow current")
  selector <- maybe (pure Store.Current) (fmap Store.ById . parseRevision) request.revision
  revision <- resolveAuthorizedRevision True environment caller publication selector
  let pinned = if request.followCurrent then Nothing else Just (revisionIdText revision.revisionId)
  secret <- liftIO (getRandomBytes 32 :: IO Bytes.ByteString)
  candidate <- liftIO (KindID.genKindID @"share")
  now <- liftIO signer.clock
  let author = actor caller
      fingerprint = digestIntent publication author key request
      identifier = KindID.toText candidate
      expiry = addUTCTime (fromIntegral duration) now
      audienceName = Text.pack (show request.audience)
  reserved <-
    db environment $
      Shares.reserveShare
        (KindID.toText publication)
        author.principal
        (Domain.operationKeyText key)
        fingerprint
        identifier
        (shareDigest secret)
        pinned
        audienceName
        request.note
        expiry
  stored <- maybe (throwError (Failed Problems.operationKeyConflict "The key already names another share request")) pure reserved
  url <-
    if stored.state == Shares.Pending && stored.expiresAt > now
      then do
        share <- parseIdentifier Problems.shareId (KindID.parseText @"share") stored.identifier
        provider (environment.authority.changeShare publication share True)
        db environment (Shares.activateShare administrative stored.identifier now)
        pure (Just (config.base <> "/s/" <> decodeUtf8 (Base64.encodeUnpadded secret)))
      else pure Nothing
  pure (ShareCreated stored.identifier url stored.expiresAt)

revokeGuestShare :: Management -> Auth.VerifiedCaller -> PublicationId -> ShareId -> Operation ShareRevoked
revokeGuestShare environment caller publication share = withRoleFence environment publication $ do
  authorize environment True caller Auth.Manage (Auth.ExistingPublication publication)
  administrative <- inheritedAuthority environment caller publication [Auth.Manage]
  let identifier = KindID.toText share
  now <- liftIO (maybe getCurrentTime (.clock) environment.viewGrants)
  existed <- db environment (Shares.revokeShare administrative (KindID.toText publication) identifier (actor caller).principal now)
  unless existed (throwError Hidden)
  provider (environment.authority.changeShare publication share False)
  pure (ShareRevoked identifier)

redeemShare :: Management -> Text -> IO (Outcome GuestView)
redeemShare environment token = do
  result <- runExceptT $ do
    secret <- either (const (throwError Hidden)) pure (Base64.decodeUnpadded (encodeUtf8 token))
    unless (Bytes.length secret == 32) (throwError Hidden)
    config <- maybe (throwError Hidden) pure environment.viewGrants
    now <- liftIO config.clock
    found <- db environment (Shares.lookupShare (shareDigest secret) now) >>= maybe (throwError Hidden) pure
    publication <- parsePublication found.publication
    share <- parseIdentifier Problems.shareId (KindID.parseText @"share") found.identifier
    (state, detailsMaybe) <- publicationState environment publication
    unless (state.status == Domain.Active) (throwError Hidden)
    details <- maybe (throwError Hidden) pure detailsMaybe
    selector <- maybe (pure Store.Current) (fmap Store.ById . parseRevision) found.revision
    revision <- db environment (Store.resolveRevision publication selector) >>= maybe (throwError Hidden) pure
    unless (isNothing revision.withdrawnAt) (throwError Hidden)
    decision <- liftIO (environment.authority.checkShare publication share)
    case decision of
      Left Auth.Denied -> throwError Hidden
      _ -> liftEither providerFailure decision
    let lifetime = min config.lifetime (floor (found.expiresAt `diffUTCTime` now))
    unless (lifetime > 0) (throwError Hidden)
    signer <- liftIO config.signer
    (signed, claims) <-
      liftEither (const (dependencyDown Problems.viewSigningUnavailable "view_signing")) $
        Grant.mintGrant signer config.domain now lifetime publication revision.revisionId (Grant.ShareGrant found.identifier)
    pure (GuestView details.title revision.sequence (Grant.grantUrl signed claims) (Grant.publicationOrigin config.domain publication) config.lifetime)
  pure (either failureResponse Success result)

shareDigest :: Bytes.ByteString -> Text
shareDigest = Manifest.digestText . Manifest.hashBytes . Lazy.fromStrict

publicationState :: Management -> PublicationId -> Operation (Domain.PublicationState, Maybe Domain.PublicationMetadata)
publicationState environment publication = do
  record <- db environment (Store.readPublication publication)
  case record of
    Just found@(state, _) | state.status /= Domain.Erased -> pure found
    _ -> throwError Hidden

createPublication :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> PublicationDraft -> Operation MutationResult
createPublication environment caller publication key draft = do
  target <- traverse parseCollection draft.collection
  withMembershipFences environment publication [target] $ do
    authorize environment True caller Auth.Create (Auth.NewPublication publication)
    let principal = Auth.callerPrincipal caller
        details = metadata draft
    when (Text.null (Text.strip details.title)) (throwError (Failed Problems.title "A publication title is required"))
    (owner, relations) <- case principal.kind of
      Auth.Person -> pure (principal.subject, [Auth.PutRelation principal.subject Auth.Owner])
      Auth.Agent (Auth.OwnedBy owner) -> pure (owner, [Auth.PutRelation owner Auth.Owner, Auth.PutRelation principal.subject Auth.Editor])
      Auth.Agent Auth.Unowned -> throwError MissingOwner
      Auth.Agent Auth.OwnerUnavailable -> throwError (dependencyDown Problems.authorizationUnavailable "authorization")
    let ownerKey = subjectText owner
        mutation = Domain.CreatePublication ownerKey details
    previous <- db environment (Store.lookupPublicationReceipt publication (actor caller) key mutation)
    case previous of
      Just result -> do
        accepted <- liftEither domainFailure result
        matches <- db environment (Store.matchesPublicationProvisioning publication (actor caller) key ownerKey details target)
        case matches of
          Just True -> pure (resultValue publication False accepted)
          Just False -> throwError (Failed Problems.operationKeyConflict "The original creation named another collection")
          Nothing -> membershipBusy
      Nothing -> do
        state <- db environment (Store.readPublication publication)
        unless (isNothing state) (throwError (Failed Problems.publicationExists "This publication identity is already reserved"))
        existing <- db environment (Store.matchesPublicationProvisioning publication (actor caller) key ownerKey details target)
        when (existing == Just False) (throwError (Failed Problems.publicationExists "This publication identity is already reserved"))
        guardDeletion environment [target]
        administrative <- maybe (pure False) (requireContribution environment caller) target
        reserved <- db environment (Store.claimPublicationProvisioning publication (actor caller) key ownerKey details target)
        unless reserved (throwError (Failed Problems.publicationExists "This publication identity is already reserved"))
        let author = actor caller
            original = ("create" :: Text, ownerKey, details)
            digest = digestIntent publication author key
            fingerprint = case target of
              Nothing -> digestIntent publication author key original
              Just c -> digest (original, c)
            changes = relations <> [Auth.LinkPolicy] <> maybe [] (pure . Auth.JoinCollection) target
            intent = Roles.RoleIntent author.principal author.agentSession (Domain.operationKeyText key) fingerprint changes Nothing (Just administrative)
        provider (environment.authority.changeRelations publication fingerprint changes)
        now <- liftIO getCurrentTime
        let onCommit _ = do
              PolicyLinks.markLinked publication
              forM_ target (Roles.recordCreatedMembership publication intent now)
        result <- db environment (Store.submitPublicationWith publication author key mutation onCommit) >>= liftEither domainFailure
        pure (resultValue publication False result)

configureRole :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> RoleRequest -> Operation MutationResult
configureRole environment caller publication key request =
  changeRole environment caller publication key Auth.Manage ("role" :: Text, request) $ \_ -> do
    let eligibility = if request.present then Auth.ActiveOnly else Auth.AnyLifecycle
    target <- provider (environment.authority.resolveSubject eligibility request.principal)
    let role = case request.role of
          Manager -> Auth.Manager
          Editor -> Auth.Editor
          Commenter -> Auth.Commenter
          Viewer -> Auth.Viewer
        change = if request.present then Auth.PutRelation else Auth.RemoveRelation
    pure ([change target role], Nothing)

transferOwner :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> TransferOwnership -> Operation MutationResult
transferOwner environment caller publication key request =
  changeRole environment caller publication key Auth.Erase ("transfer" :: Text, request) $ \state -> do
    prior <- maybe (throwError MissingOwner) pure state.owner
    if prior == request.owner
      then pure ([], Nothing)
      else do
        old <- provider (environment.authority.resolveSubject Auth.AnyLifecycle prior)
        new <- provider (environment.authority.resolveSubject Auth.ActiveOnly request.owner)
        case new of
          Auth.AgentSubject _ -> throwError (Failed Problems.owner "A publication owner must be a person or team")
          _ -> pure ([Auth.PutRelation new Auth.Owner, Auth.RemoveRelation old Auth.Owner], Just (subjectText new))

changeRole :: (ToJSON a) => Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> Auth.Permission -> a -> (Domain.PublicationState -> Operation ([Auth.RelationChange], Maybe Text)) -> Operation MutationResult
changeRole environment caller publication key permission request plan =
  settleMembership environment publication
    >> withRoleFence
      environment
      publication
      ( do
          authorize environment True caller permission target
          pending <- db environment (Roles.pendingRoleIntent publication)
          case pending of
            Nothing -> pure ()
            Just intent | isJust (Roles.membershipChange intent) -> membershipBusy
            Just intent -> applyRole environment publication intent >> pure ()
          authorize environment True caller permission target
          previous <- db environment (Roles.readRoleIntent publication author.principal operation)
          case previous of
            Just (intent, Just result)
              | intent.fingerprint == fingerprint -> decodeReceipt result
              | otherwise -> throwError (Failed Problems.operationKeyConflict "The operation key already names a different role change")
            Just (_, Nothing) -> throwError (dependencyDown Problems.databaseUnavailable "database")
            Nothing -> do
              (state, _) <- publicationState environment publication
              (changes, owner) <- plan state
              administrative <- inheritedAuthority environment caller publication [permission]
              let intent = Roles.RoleIntent author.principal author.agentSession operation fingerprint changes owner (Just administrative)
              db environment (Roles.reserveRoleIntent publication intent)
              applyRole environment publication intent
      )
  where
    target = Auth.ExistingPublication publication
    author = actor caller
    operation = Domain.operationKeyText key
    fingerprint = digestIntent publication author key request

applyRole :: Management -> PublicationId -> Roles.RoleIntent -> Operation MutationResult
applyRole environment publication intent = do
  unless (null intent.relations) $
    provider (environment.authority.changeRelations publication intent.fingerprint intent.relations)
  completedAt <- liftIO getCurrentTime
  case intent.owner of
    Just owner -> do
      let author = Domain.CommandActor intent.actor intent.session
      key <- maybe (throwError (dependencyDown Problems.databaseUnavailable "database")) pure (Domain.operationKey ("role-transfer:" <> intent.fingerprint))
      accepted <-
        db
          environment
          ( Store.submitPublicationAudited (fromMaybe False intent.administrative) publication author key (Domain.TransferPublicationOwner owner) $ \result ->
              void $ Roles.finishRoleIntent publication intent completedAt (resultValue publication False result)
          )
          >>= liftEither domainFailure
      pure (resultValue publication False accepted)
    Nothing -> do
      (state, _) <- publicationState environment publication
      let result = MutationResult (KindID.toText publication) Nothing (revisionIdText <$> state.current) (not (null intent.relations)) False
      db environment (runTransaction (void $ Roles.finishRoleIntent publication intent completedAt result))
      pure result

withRoleFence :: Management -> PublicationId -> Operation a -> Operation a
withRoleFence environment publication operation = ExceptT $ do
  locked <- Roles.withRoleFence environment.publisher.database publication (runExceptT operation)
  pure (either (const (Left (dependencyDown Problems.databaseUnavailable "database"))) id locked)

digestIntent :: (ToJSON a) => PublicationId -> Domain.CommandActor -> Domain.OperationKey -> a -> Text
digestIntent publication author key request =
  Manifest.digestText (Manifest.hashBytes (encode (KindID.toText publication, author, Domain.operationKeyText key, request)))

listActivity :: Management -> PublicationId -> PageRequest -> [ActivityKindParam] -> Operation (Either RelayPageError (Connection ActivityEntry))
listActivity environment publication page parameters =
  case traverse parse parameters of
    Left rejected -> pure (Left rejected)
    Right kinds -> do
      rows <- readPage environment page id (Activity.readActivityPage publication kinds page)
      traverse (traverse (liftEither invalidActivity . activityEntry)) rows
  where
    parse (ActivityKindParam name) =
      maybe (Left (invalidFilter "kind" "Unknown activity kind")) Right (Activity.parseKind name)
    invalidActivity _ = Failed Problems.internalError "The stored activity entry could not be decoded"

activityEntry :: Activity.ActivityRow -> Either String ActivityEntry
activityEntry row =
  parseEither (withObject "Activity details" parse) entry.details
  where
    entry = row.entry
    parse details =
      ActivityEntry
        (showText row.activityId)
        (ActivityKindWire entry.kind)
        entry.recordedAt
        entry.actor
        entry.administrative
        entry.agentSession
        entry.revisionId
        entry.revisionSequence
        <$> details .:? "title"
        <*> details .:? "label"
        <*> details .:? "reason"
        <*> details .:? "replacement"
        <*> details .:? "setCurrent"
        <*> details .:? "owner"
        <*> details .:? "share"
        <*> details .:? "audience"
        <*> details .:? "expiresAt"
        <*> (fmap (mapMaybe roleChange) <$> details .:? "changes")
        <*> details .:? "project"
        <*> details .:? "slug"
        <*> details .:? "analyticsEnabled"
        <*> details .:? "collection"
        <*> details .:? "previous"
    roleChange = \case
      Auth.PutRelation subject relation -> Just (RoleChangeView (subjectText subject) (roleText relation) True)
      Auth.RemoveRelation subject relation -> Just (RoleChangeView (subjectText subject) (roleText relation) False)
      Auth.LinkPolicy -> Nothing
      Auth.JoinCollection _ -> Nothing
      Auth.LeaveCollection _ -> Nothing
    roleText = \case
      Auth.Owner -> "owner"
      Auth.Manager -> "manager"
      Auth.Editor -> "editor"
      Auth.Commenter -> "commenter"
      Auth.Viewer -> "viewer"

roleAssignment :: RoleName -> Auth.Subject -> RoleAssignment
roleAssignment role subject = RoleAssignment (subjectText subject) kind role
  where
    kind = case subject of
      Auth.PersonSubject _ -> PersonKind
      Auth.AgentSubject _ -> AgentKind
      Auth.TeamMembers _ -> TeamKind

listPublications ::
  Management ->
  Auth.VerifiedCaller ->
  PageRequest ->
  Maybe (Either Text PublicationStatusFilter) ->
  Maybe (Either Text PublicationRelationFilter) ->
  Maybe (Either Text Text) ->
  Maybe (Either Text Text) ->
  Operation (Either RelayPageError (Connection PublicationSummary))
listPublications environment caller page rawStatus rawRelation rawQuery rawCollection =
  case filters of
    Left rejected -> pure (Left rejected)
    Right (status, relation, query, collection) -> do
      let permission = case relation of
            AnyRelation -> Auth.View
            Granted -> Auth.ViewGranted
            Owned -> Auth.Own
            Managed -> Auth.Manage
            Editable -> Auth.Publish
      allowed <- visible permission
      identifiers <- case status of
        StatusActive -> pure allowed
        StatusArchived | permission == Auth.Manage -> pure allowed
        StatusArchived -> Set.intersection allowed <$> visible Auth.Manage
      let statusName = case status of StatusActive -> "active"; StatusArchived -> "archived"
          selection = Catalog.CatalogFilter (Just (Set.toList identifiers)) (Just statusName) Nothing query collection
      rows <- readPage environment page id (Catalog.listCatalog selection page)
      traverse
        ( \connection -> do
            visibleCollections <- visibleTitles environment caller (toList connection)
            pure (fmap (publicationSummary environment visibleCollections) connection)
        )
        rows
  where
    filters =
      (,,,)
        <$> (fromMaybe StatusActive <$> parseFilter "status" rawStatus)
        <*> (fromMaybe AnyRelation <$> parseFilter "relation" rawRelation)
        <*> (parseFilter "q" rawQuery >>= traverse validateQuery)
        <*> (parseFilter "collection" rawCollection >>= traverse (either (const (Left (invalidFilter "collection" "Invalid collection identifier"))) Right . KindID.parseText @"col"))
    validateQuery query
      | Text.any (== '\NUL') query = Left (invalidFilter "q" "The title query contains a null character")
      | otherwise = Right query
    visible permission = provider (Auth.visiblePublicationsWith environment.authority caller permission)

parseFilter :: Text -> Maybe (Either Text a) -> Either RelayPageError (Maybe a)
parseFilter parameter = traverse (either (Left . invalidFilter parameter) Right)

readPage :: Management -> PageRequest -> (a -> b) -> Either CursorError (Eff DatabaseEffects (Connection a)) -> Operation (Either RelayPageError (Connection b))
readPage environment page convert = \case
  Left rejected -> pure (Left (cursorRejected page rejected))
  Right query -> Right . fmap convert <$> db environment query

visibleTitles :: Management -> Auth.VerifiedCaller -> [Catalog.CatalogRow] -> Operation (Set.Set CollectionId)
visibleTitles env caller rows = do
  let ids = Set.toList (Set.fromList (mapMaybe (.collection) rows))
  if null ids
    then pure Set.empty
    else do
      allowed <- provider (env.authority.checkMany (Auth.callerPrincipal caller) [(Auth.View, Auth.ExistingCollection c) | c <- ids])
      pure (Set.fromList [c | (c, True) <- zip ids allowed])

publicationSummary :: Management -> Set.Set CollectionId -> Catalog.CatalogRow -> PublicationSummary
publicationSummary environment visible row =
  PublicationSummary
    { publication = row.publication,
      title = fromMaybe "" row.title,
      description = row.description,
      status = row.status,
      owner = row.owner,
      createdAt = row.createdAt,
      updatedAt = row.updatedAt,
      current = fmap summary row.current,
      revisionCount = row.revisionCount,
      association = associationView <$> row.association,
      collection = (\c -> CollectionRef (KindID.toText c) (if Set.member c visible then row.collectionTitle else Nothing)) <$> row.collection
    }
  where
    summary (revision, number) =
      CurrentRevisionSummary (revisionIdText revision) number (viewerUrlFor environment row.publication revision)

publicationDetail :: Management -> Auth.VerifiedCaller -> PublicationId -> Operation PublicationDetail
publicationDetail environment caller publication = do
  row <- db environment (Catalog.readCatalogRow publication) >>= maybe (throwError Hidden) pure
  when (row.status == "erased") (throwError Hidden)
  when (row.status == "archived") (authorize environment False caller Auth.Manage target)
  decisions <- provider (environment.authority.checkMany (Auth.callerPrincipal caller) [(permission, target) | (permission, _) <- capabilities])
  policy <- db environment (Store.readAnalytics publication) >>= maybe (throwError Hidden) pure
  titles <- visibleTitles environment caller [row]
  pure (PublicationDetail (publicationSummary environment titles row) [name | ((_, name), True) <- zip capabilities decisions] policy.enabled)
  where
    target = Auth.ExistingPublication publication
    capabilities =
      [ (Auth.View, "view"),
        (Auth.ViewHistory, "view_history"),
        (Auth.Publish, "publish"),
        (Auth.Manage, "manage"),
        (Auth.Erase, "erase"),
        (Auth.ShareInternal, "share_internal"),
        (Auth.ShareExternal, "share_external")
      ]

listRevisions :: Management -> PublicationId -> PageRequest -> Maybe (Either Text Bool) -> Operation (Either RelayPageError (Connection RevisionView))
listRevisions environment publication page includeWithdrawn =
  case parseFilter "includeWithdrawn" includeWithdrawn of
    Left rejected -> pure (Left rejected)
    Right include -> readPage environment page render (Catalog.listRevisions publication (fromMaybe True include) page)
  where
    render row =
      RevisionView
        { revision = revisionIdText row.revision,
          sequence = row.sequence,
          digest = row.digest,
          author = row.author,
          agentSession = row.agentSession,
          publishedAt = row.publishedAt,
          withdrawnAt = row.withdrawnAt,
          message = row.message,
          viewerUrl = viewerUrl environment publication row.revision
        }

revisionView :: Management -> PublicationId -> Domain.RevisionRecord -> Operation RevisionView
revisionView environment publication revision = do
  details <- db environment (Store.readRevisionMetadata publication revision.revisionId)
  pure $
    RevisionView
      { revision = revisionIdText revision.revisionId,
        sequence = revision.sequence,
        digest = revision.digest,
        author = revision.author,
        agentSession = revision.agentSession,
        publishedAt = revision.publishedAt,
        withdrawnAt = revision.withdrawnAt,
        message = details >>= (.message) . fst,
        viewerUrl = viewerUrl environment publication revision.revisionId
      }

prepare :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> ManifestDraft -> Operation PrepareResult
prepare environment caller publication key draft = do
  entry <- traverse (parseValue Problems.entryPath Manifest.relativePath) draft.entryPath
  files <- traverse manifestFile draft.files
  manifest <- liftEither manifestFailure $ Manifest.makeManifest environment.publisher.limits entry files
  prepared <- db environment (Storage.prepareRevision environment.publisher publication (actor caller) key manifest) >>= liftEither storageFailure
  let missing = Set.fromList prepared.missing
      entries = Map.fromList [(file.sha256Digest, file) | file <- Manifest.manifestFiles manifest]
  uploads <- case environment.directUpload of
    Nothing -> pure []
    Just sign -> forM (Map.elems (Map.restrictKeys entries missing)) $ \file -> do
      signed <- liftIO (sign prepared.uploadId file) >>= liftEither (const (dependencyDown Problems.uploadSigningUnavailable "upload_signing"))
      pure (UploadTarget (Manifest.digestText file.sha256Digest) signed.url signed.headers)
  pure (PrepareResult (KindID.toText prepared.uploadId) (revisionIdText prepared.revisionId) (map Manifest.digestText prepared.missing) uploads)
  where
    manifestFile file =
      Manifest.ManifestFile
        <$> parseValue Problems.path Manifest.relativePath file.path
        <*> parseValue Problems.digest Manifest.sha256 file.sha256
        <*> parseValue Problems.fileSize Manifest.byteSize (toInteger file.size)
        <*> parseValue Problems.mediaType Manifest.mediaType file.mediaType

uploadFile :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> Text -> Text -> SourceIO UploadBytes -> Operation UploadResult
uploadFile environment caller publication key uploadId digest source = do
  upload <- parseIdentifier Problems.uploadId (KindID.parseText @"upload") uploadId
  sha <- parseValue Problems.digest Manifest.sha256 digest
  result <- liftIO $ unSourceT source $ \start -> do
    cursor <- newIORef start
    let pull =
          readIORef cursor >>= \case
            Stop -> pure Bytes.empty
            Error _ -> ioError (userError "Request body could not be read")
            Skip next -> writeIORef cursor next >> pull
            Effect advance -> advance >>= writeIORef cursor >> pull
            Yield (UploadBytes chunk) next -> do
              writeIORef cursor next
              if Bytes.null chunk then pull else pure chunk
    runDatabase environment (Storage.stageFile environment.publisher publication (actor caller) key upload sha pull)
  outcome <- liftEither storeFailure result
  case outcome of
    Left (Storage.StorageFailure (Storage.AlreadyExists _)) -> pure (UploadResult True)
    other -> UploadResult True <$ liftEither storageFailure other

publish :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> PublishRequest -> Operation PublishResult
publish environment caller publication key request = do
  upload <- parseIdentifier Problems.uploadId (KindID.parseText @"upload") request.uploadId
  expected <- precondition request.expectedCurrent
  let details = Domain.RevisionMetadata request.message Nothing
  result <-
    db environment (Storage.publishRevision environment.publisher publication (actor caller) key upload details expected request.setCurrent)
      >>= liftEither storageFailure
  revision <- maybe (throwError (dependencyDown Problems.databaseUnavailable "database")) pure result.resultRevision
  published <- db environment (Store.resolveRevision publication (Store.ById revision)) >>= maybe (throwError Hidden) pure
  following <-
    if result.changed && result.resultCurrent == Just revision
      then do
        now <- liftIO (maybe getCurrentTime (.clock) environment.viewGrants)
        db environment (Shares.activeFollowCount (KindID.toText publication) now)
      else pure 0
  -- The revision is published. An association failure is reported beside it
  -- and never undoes the publish.
  (association, associationFailure) <- case request.association of
    Nothing -> (,Nothing) <$> db environment (Store.readAssociation publication)
    Just wanted -> do
      associationKey <- derivedAssociationKey key
      outcome <- liftIO (runExceptT (associatePublication environment caller publication associationKey wanted))
      case outcome of
        Right (associated, _) -> pure (Just associated, Nothing)
        Left failure -> do
          current <- either (const Nothing) id <$> liftIO (runDatabase environment (Store.readAssociation publication))
          pure (current, Just (AssociationFailure (failureProblem failure) (Domain.operationKeyText associationKey)))
  pure $
    PublishResult
      { publication = KindID.toText publication,
        revision = revisionIdText revision,
        sequence = published.sequence,
        digest = published.digest,
        viewerUrl = viewerUrl environment publication revision,
        current = revisionIdText <$> result.resultCurrent,
        changed = result.changed,
        moriUri = (\value -> Domain.publicationMoriUri value (Just published.sequence)) <$> association,
        externalFollowCount = following,
        association = associationView <$> association,
        associationFailure = associationFailure
      }

-- | A stable, valid key for the association step of one publish request.
derivedAssociationKey :: Domain.OperationKey -> Operation Domain.OperationKey
derivedAssociationKey key =
  maybe (throwError (dependencyDown Problems.databaseUnavailable "database")) pure $
    Domain.operationKey ("association:" <> Text.take 64 (Manifest.digestText (Manifest.hashBytes (Lazy.fromStrict (encodeUtf8 (Domain.operationKeyText key))))))

-- | Associate a publication with a Mori project. A first association needs
-- publish rights on the publication and on the project. Moving an associated
-- publication also needs manage rights. The prior association the caller was
-- authorized against is a precondition of the command.
associatePublication :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> AssociationRequest -> Operation (Domain.ProjectAssociation, Bool)
associatePublication environment caller publication key request = withRoleFence environment publication $ do
  authorize environment True caller Auth.Publish target
  unless (isJust (Domain.projectSegments request.project)) $
    throwError (Failed Problems.project "The project must be a Mori project URI such as mori://namespace/project")
  unless (Domain.validSlug request.slug) $
    throwError (Failed Problems.slug "The slug must be 1 to 96 lowercase letters and digits joined by single hyphens")
  _ <- publicationState environment publication
  existing <- db environment (Store.readAssociation publication)
  requested <- case existing of
    -- An exact repeat of the stored association needs no project lookup.
    Just current | current.project == request.project && current.slug == request.slug -> pure current
    _ -> (\canonical -> Domain.ProjectAssociation canonical request.slug) <$> canonicalProject environment request.project
  moving <-
    if existing == Just requested
      then pure False
      else do
        authorize environment True caller Auth.PublishInto (Auth.Project requested.project)
        when (isJust existing) (authorize environment True caller Auth.Manage target)
        pure (isJust existing)
  administrative <- if moving then inheritedAuthority environment caller publication [Auth.Manage] else pure False
  result <-
    db environment (Store.submitPublicationAudited administrative publication (actor caller) key (Domain.AssociateProject existing requested) (const (pure ())))
      >>= liftEither domainFailure
  pure (requested, result.changed)
  where
    target = Auth.ExistingPublication publication

dissociatePublication :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> () -> Operation AssociationResult
dissociatePublication environment caller publication key () = withRoleFence environment publication $ do
  _ <- publicationState environment publication
  existing <- db environment (Store.readAssociation publication)
  administrative <- inheritedAuthority environment caller publication [Auth.Manage]
  result <-
    db environment (Store.submitPublicationAudited administrative publication (actor caller) key (Domain.DissociateProject existing) (const (pure ())))
      >>= liftEither domainFailure
  pure (AssociationResult (KindID.toText publication) Nothing result.changed)

canonicalProject :: Management -> Text -> Operation Text
canonicalProject environment reference = do
  resolution <- liftIO (environment.moriProjects.normalizeProject reference)
  case resolution of
    ProjectCanonical canonical -> pure canonical
    ProjectUnknown -> throwError (Failed Problems.projectUnknown "Mori has no project with this reference")
    ProjectMalformed -> throwError (Failed Problems.project "Mori does not recognize this as a project reference")
    ProjectUnavailable -> throwError (dependencyDown Problems.referenceUnavailable "Mori")

associationView :: Domain.ProjectAssociation -> AssociationView
associationView association = AssociationView association.project association.slug (Domain.publicationMoriUri association Nothing)

viewerUrl :: Management -> PublicationId -> RevisionId -> Text
viewerUrl environment publication = viewerUrlFor environment (KindID.toText publication)

viewerUrlFor :: Management -> Text -> RevisionId -> Text
viewerUrlFor environment publication revision =
  Text.dropWhileEnd (== '/') environment.viewerBase <> "/publications/" <> publication <> "/revisions/" <> revisionIdText revision

mutate :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> Domain.PublicationMutation -> Operation MutationResult
mutate environment caller publication key mutation = do
  administrative <- inheritedAuthority environment caller publication [Auth.Manage]
  result <-
    db environment (Store.submitPublicationAudited administrative publication (actor caller) key mutation (const (pure ())))
      >>= liftEither domainFailure
  pure (resultValue publication False result)

mutationOutcome :: PublicationId -> Either Storage.PublishFailure Domain.PublicationResult -> Operation MutationResult
mutationOutcome publication (Left (Storage.CleanupPending committed _)) = pure (resultValue publication True committed)
mutationOutcome publication outcome = resultValue publication False <$> liftEither storageFailure outcome

resultValue :: PublicationId -> Bool -> Domain.PublicationResult -> MutationResult
resultValue publication pending result =
  MutationResult (KindID.toText publication) (revisionIdText <$> result.resultRevision) (revisionIdText <$> result.resultCurrent) result.changed pending

metadata :: PublicationDraft -> Domain.PublicationMetadata
metadata draft = Domain.PublicationMetadata draft.title draft.description

actor :: Auth.VerifiedCaller -> Domain.CommandActor
actor caller =
  let principal = Auth.callerPrincipal caller
   in Domain.CommandActor (subjectText principal.subject) principal.session

subjectText :: Auth.Subject -> Text
subjectText = \case
  Auth.PersonSubject principal -> principal
  Auth.AgentSubject principal -> principal
  Auth.TeamMembers team -> team

precondition :: Maybe CurrentPrecondition -> Operation Domain.ExpectedCurrent
precondition Nothing = pure Domain.AnyCurrent
precondition (Just expected) = Domain.ExpectCurrent <$> traverse parseRevision expected.revision

parseRevision :: Text -> Operation RevisionId
parseRevision = liftEither (const (Failed Problems.revisionId "Invalid revision identity")) . parseRevisionId

parsePublication :: Text -> Operation PublicationId
parsePublication = parseIdentifier Problems.publicationId (KindID.parseText @"pub")

parseIdentifier :: ProblemSpec -> (Text -> Either e a) -> Text -> Operation a
parseIdentifier spec parse = liftEither (const (Failed spec "Invalid identity")) . parse

parseValue :: ProblemSpec -> (a -> Maybe b) -> a -> Operation b
parseValue spec parse = maybe (throwError (Failed spec "Invalid manifest field")) pure . parse

db :: Management -> Eff DatabaseEffects a -> Operation a
db environment action = liftIO (runDatabase environment action) >>= liftEither storeFailure

runDatabase :: Management -> Eff DatabaseEffects a -> IO (Either StoreError a)
runDatabase Management {database} = database

liftEither :: (e -> Failure) -> Either e a -> Operation a
liftEither convert = either (throwError . convert) pure

manifestFailure :: Manifest.ManifestError -> Failure
manifestFailure = \case
  Manifest.TooManyFiles maximumFiles -> Failed Problems.maxFiles ("Maximum manifest file count is " <> showText maximumFiles)
  Manifest.FileTooLarge _ maximumBytes -> Failed Problems.maxFileBytes ("Maximum file size in bytes is " <> showText maximumBytes)
  Manifest.ManifestTooLarge maximumBytes -> Failed Problems.maxTotalBytes ("Maximum bundle size in bytes is " <> showText maximumBytes)
  Manifest.DuplicatePath path -> Failed Problems.manifest ("The manifest repeats the path " <> Manifest.pathText path)
  Manifest.MissingEntry path -> Failed Problems.manifest ("The manifest does not contain the entry point " <> Manifest.pathText path)
  Manifest.EntryIsNotHtml path -> Failed Problems.manifest ("The entry point must be HTML: " <> Manifest.pathText path)

storageFailure :: Storage.PublishFailure -> Failure
storageFailure = \case
  Storage.InvalidManifest failure -> manifestFailure failure
  Storage.ManifestTooLong -> Failed Problems.maxManifestBytes "The canonical manifest exceeds the configured byte limit"
  Storage.StorageFailure (Storage.ObjectTooLarge _ cap) -> Failed Problems.maxFileBytes ("Maximum uploaded bytes for the declaration is " <> showText cap)
  Storage.StorageFailure (Storage.SizeMismatch _) -> Failed Problems.fileSize "Uploaded size does not match the declaration"
  Storage.StorageFailure (Storage.DigestMismatch _) -> Failed Problems.digest "Uploaded digest does not match the declaration"
  Storage.StorageFailure (Storage.MediaMismatch _ _) -> Failed Problems.mediaType "Uploaded media does not match the declaration"
  Storage.StorageFailure (Storage.MissingObject _) -> Failed Problems.uploadMissing "A declared upload is missing"
  Storage.StorageFailure (Storage.GenerationChanged _) -> Failed Problems.generationChanged "The uploaded generation changed"
  Storage.StorageFailure _ -> dependencyDown Problems.storageUnavailable "storage"
  Storage.DomainFailure failure -> domainFailure failure
  Storage.AttemptMissing -> Hidden
  Storage.AttemptConflict -> Failed Problems.operationKeyConflict "The operation key already names another manifest"
  Storage.AttemptExpired -> Failed Problems.uploadExpired "The upload attempt has expired"
  Storage.FileNotDeclared -> Failed Problems.fileNotDeclared "The manifest does not declare this digest"
  Storage.InvalidEntryText _ -> Failed Problems.entryText "The HTML entry point cannot be decoded"
  Storage.CleanupPending _ _ -> dependencyDown Problems.storageUnavailable "storage"
  Storage.InvalidThumbnail -> dependencyDown Problems.storageUnavailable "storage"
  Storage.CouldNotLockStorage -> dependencyDown Problems.databaseUnavailable "database"

domainFailure :: Domain.PublicationFailure -> Failure
domainFailure = \case
  Domain.PublicationMissing -> Hidden
  Domain.CurrentConflict current -> StaleCurrent current
  Domain.InvalidRevision _ -> Hidden
  Domain.InvalidMetadata -> Failed Problems.metadata "Invalid publication or revision metadata"
  Domain.PublicationStreamFailure -> dependencyDown Problems.databaseUnavailable "database"
  Domain.ConcurrentWrite -> dependencyDown Problems.databaseUnavailable "database"
  Domain.PublicationAlreadyExists -> Failed Problems.publicationExists "This publication identity is already reserved"
  Domain.InvalidLifecycle Domain.Active -> Failed Problems.publicationConflict "The publication is active"
  Domain.InvalidLifecycle Domain.Archived -> Failed Problems.publicationConflict "The publication is archived"
  Domain.InvalidLifecycle Domain.Erased -> Failed Problems.publicationConflict "The publication has been erased"
  Domain.RevisionAlreadyExists _ -> Failed Problems.publicationConflict "The revision already exists"
  Domain.InvalidReplacement -> Failed Problems.publicationConflict "The replacement revision is ineligible"
  Domain.SequenceExhausted -> Failed Problems.publicationConflict "The publication has no remaining revision numbers"
  Domain.OperationKeyConflict -> Failed Problems.operationKeyConflict "The operation key already names another publication change"
  Domain.SlugTaken -> Failed Problems.slugTaken "Another publication already uses this slug in the project"
  Domain.AssociationChanged _ -> Failed Problems.associationChanged "The association changed during the request; read it and retry"

storeFailure :: StoreError -> Failure
storeFailure = \case
  PoolAcquisitionTimeout -> unavailable
  ConnectionLost _ -> unavailable
  TransientTransactionFailure _ _ -> unavailable
  WrongExpectedVersion {} -> unavailable
  _ -> Failed Problems.internalError "The publication store could not complete the operation"
  where
    unavailable = dependencyDown Problems.databaseUnavailable "database"

failureResponse :: Failure -> Outcome a
failureResponse = \case
  Failed spec detail -> Problems.problemOutcome spec detail
  Unauthorized -> Problems.problemOutcome Problems.invalidCredentials "Valid authorization credentials are required"
  PermissionDenied -> Problems.problemOutcome Problems.permissionDenied "The caller has no permission for this operation"
  MissingOwner -> Problems.problemOutcome Problems.ownerRequired "The agent needs an active accountable owner"
  Hidden -> Problems.problemOutcome Problems.publicationUnavailable "The requested resource is unavailable"
  StaleCurrent current ->
    Conflict
      (Problems.problem Problems.currentConflict "The supplied current revision precondition failed")
        { actualCurrent = revisionIdText <$> current
        }

failureProblem :: Failure -> Problem
failureProblem failure = case failureResponse failure :: Outcome () of
  BadRequest value -> value
  Unauthenticated value -> value
  Forbidden value -> value
  NotFound value -> value
  Conflict value -> value
  LimitExceeded value -> value
  InternalFault value -> value
  Unavailable value -> value
  Success () -> Problems.problem Problems.internalError "The association step returned no problem"

-- | A request problem with its public code.
failed :: ProblemSpec -> Text -> Failure
failed = Failed

dependencyDown :: ProblemSpec -> Text -> Failure
dependencyDown spec dependency = Failed spec ("Could not reach " <> dependency)

showText :: (Show a) => a -> Text
showText = Text.pack . show

parseCollection :: Text -> Operation CollectionId
parseCollection = either (const (throwError (Failed Problems.collectionId "Invalid collection identifier"))) pure . KindID.parseText @"col"

collectionMissing :: Operation a
collectionMissing = throwError (Failed Problems.collectionUnavailable "Collection unavailable")

membershipBusy :: Operation a
membershipBusy = throwError (dependencyDown Problems.databaseUnavailable "database")

decodeReceipt :: (Json.FromJSON a) => Json.Value -> Operation a
decodeReceipt value = case Json.fromJSON value of
  Json.Success result -> pure result
  Json.Error _ -> membershipBusy

currentMembership :: Management -> PublicationId -> Operation (Maybe CollectionId)
currentMembership env p = db env (runTransaction (Collections.readMembership p))

-- Take every collection fence in identifier order, before the publication fence.
withMembershipFences :: Management -> PublicationId -> [Maybe CollectionId] -> Operation a -> Operation a
withMembershipFences env p ids action = foldr lock (withRoleFence env p action) (Set.toAscList (Set.fromList (mapMaybe id ids)))
  where
    lock c operation = ExceptT $ do
      locked <- CJ.withCollectionFence env.publisher.database CJ.SharedFence c (runExceptT operation)
      pure (either (const (Left (dependencyDown Problems.databaseUnavailable "database"))) id locked)

anyMDeleting :: Management -> [Maybe CollectionId] -> Operation Bool
anyMDeleting env ids =
  or
    <$> forM
      (mapMaybe id ids)
      ( \c -> do
          pending <- db env (CJ.pendingCollectionIntent c)
          pure (((.action) <$> pending) == Just CJ.DeleteCollection)
      )

guardDeletion :: Management -> [Maybe CollectionId] -> Operation ()
guardDeletion env ids = do
  deleting <- anyMDeleting env ids
  when deleting collectionConflict

collectionConflict :: Operation a
collectionConflict = throwError (Failed Problems.collectionConflict "Collection membership is changing")

withStableMembership :: Management -> PublicationId -> Maybe CollectionId -> (Maybe CollectionId -> Operation a) -> Operation a
withStableMembership env p target action = do
  settleMembership env p
  observed <- currentMembership env p
  withMembershipFences env p [observed, target] $ do
    stable <- currentMembership env p
    unless (stable == observed) collectionConflict
    action stable

requireContribution :: Management -> Auth.VerifiedCaller -> CollectionId -> Operation Bool
requireContribution env caller c = do
  let resource = Auth.ExistingCollection c
  withExceptT (\case PermissionDenied -> Failed Problems.collectionUnavailable "Collection unavailable"; other -> other) (authorize env True caller Auth.View resource)
  authorize env True caller Auth.Contribute resource
  active <- db env (Collections.readCollection c)
  when (isNothing active) collectionMissing
  not <$> provider (env.authority.holdsDirectlyOn (Auth.callerPrincipal caller) Auth.Contribute resource)

changeMembership :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> Maybe CollectionId -> Operation MembershipResult
changeMembership env caller p key target = do
  provider (Auth.verifyCallerProof env.authority caller)
  previous <- receipt
  case previous of
    Just (intent, result) | intent.fingerprint == fingerprint -> case result of
      Just value -> decodeReceipt value
      Nothing -> settleMembership env p >> replayOr membershipBusy
    _ -> do
      check
      withStableMembership env p target $ \source -> replayOr $ do
        check
        pending <- db env (Roles.pendingRoleIntent p)
        forM_ pending $ \intent -> do
          when (isJust (Roles.membershipChange intent)) membershipBusy
          void (applyRole env p intent)
        check
        replayOr $ do
          void (publicationState env p)
          guardDeletion env [source, target]
          indirect <- maybe (pure False) (requireContribution env caller) target
          inherited <- inheritedAuthority env caller p [Auth.Manage]
          let changes = map Auth.LeaveCollection (toList source) <> map Auth.JoinCollection (toList target)
              intent = Roles.RoleIntent author.principal author.agentSession operation fingerprint (if source == target then [] else changes) Nothing (Just (indirect || inherited))
          if source == target
            then do
              let result = MembershipResult (KindID.toText p) (KindID.toText <$> target) False
              db env (runTransaction (Roles.recordSettledIntent p intent result))
              pure result
            else do
              db env (Roles.reserveRoleIntent p intent)
              applyMembership env p intent
  where
    check = authorize env True caller Auth.Manage (Auth.ExistingPublication p)
    author = actor caller
    operation = Domain.operationKeyText key
    fingerprint = digestIntent p author key ("collection" :: Text, KindID.toText <$> target)
    receipt = db env (Roles.readRoleIntent p author.principal operation)
    replayOr next =
      receipt >>= \case
        Just (intent, result)
          | intent.fingerprint == fingerprint -> maybe membershipBusy decodeReceipt result
          | otherwise -> check >> throwError (Failed Problems.operationKeyConflict "The operation key already names a different change")
        Nothing -> next

applyMembership :: Management -> PublicationId -> Roles.RoleIntent -> Operation MembershipResult
applyMembership env p intent = do
  (_, joined) <- maybe membershipBusy pure (Roles.membershipChange intent)
  provider (env.authority.changeRelations p intent.fingerprint intent.relations)
  now <- liftIO getCurrentTime
  let result = MembershipResult (KindID.toText p) (KindID.toText <$> joined) True
  db env (runTransaction (Roles.finishMembershipIntent p intent now result))
  pure result

settleMembership :: Management -> PublicationId -> Operation ()
settleMembership env p = do
  pending <- db env (Roles.pendingRoleIntent p)
  forM_ pending $ \intent -> forM_ (Roles.membershipChange intent) $ \(source, target) -> do
    let ids = [source, target]
    withMembershipFences env p ids $ do
      locked <- db env (Roles.pendingRoleIntent p)
      when (locked == Just intent) $ do
        stable <- currentMembership env p
        active <- traverse (\c -> db env (Collections.readCollection c)) (mapMaybe id ids)
        deleting <- anyMDeleting env ids
        when (stable /= source || any isNothing active || deleting) $ do
          liftIO (hPutStrLn stderr ("Inconsistent membership intent for " <> show p))
          membershipBusy
        void (applyMembership env p intent)

-- Caller already holds the role fence. The collection may itself be gone.
unlinkErased :: Management -> PublicationId -> Operation ()
unlinkErased env p = do
  job <- db env (runTransaction (Roles.readLinkCleanup p))
  forM_ job $ \c -> do
    let key = "erase:" <> KindID.toText p <> ":" <> KindID.toText c
    provider (env.authority.changeRelations p key [Auth.LeaveCollection c])
    db env (runTransaction (Roles.finishLinkCleanup p c))

recoverMembershipIntents :: Management -> IO ()
recoverMembershipIntents env = do
  recover "membership" (db env Roles.pendingIntentPublications) (settleMembership env)
  recover "unlink" (db env Roles.pendingCleanups) (\p -> withRoleFence env p (unlinkErased env p))
  where
    recover label scan retry =
      runExceptT scan >>= \case
        Left _ -> hPutStrLn stderr ("Failed to scan " <> label <> " jobs")
        Right publications -> forM_ publications $ \p ->
          runExceptT (retry p) >>= \case
            Left _ -> hPutStrLn stderr ("Failed to recover " <> label <> " for " <> show p)
            Right () -> pure ()
