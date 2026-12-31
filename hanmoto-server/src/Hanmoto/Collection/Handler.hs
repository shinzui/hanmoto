module Hanmoto.Collection.Handler (collectionServer, recoverCollectionDeletes) where

import Control.Monad (forM_, unless, void, when)
import Control.Monad.Except (ExceptT (..), runExceptT, throwError)
import Control.Monad.IO.Class (liftIO)
import Data.Aeson (Value (Null), encode, toJSON, withObject, (.:?))
import Data.Aeson.Types (parseEither)
import Data.KindID qualified as KindID
import Data.Maybe (fromMaybe, isJust, mapMaybe)
import Data.Set (Set)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time (getCurrentTime)
import Hanmoto.Api.Page (invalidFilter)
import Hanmoto.Api.Publication
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Collection.Activity qualified as Activity
import Hanmoto.Collection.Api
import Hanmoto.Collection.Store qualified as Store
import Hanmoto.Publication.Identity (CollectionId)
import Hanmoto.Publication.Manifest qualified as Manifest
import Hanmoto.Publication.Revision qualified as Domain
import Hanmoto.Publication.Storage.Publish (Publisher (..))
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.CollectionJournal
import Hanmoto.Server.Management
import Kiroku.Store.Transaction (runTransaction)
import Servant.Server (Handler)
import Servant.Server.Generic (AsServerT)
import System.IO (hPutStrLn, stderr)

collectionServer :: Maybe Management -> CollectionsRoutes (AsServerT Handler)
collectionServer settings =
  CollectionsRoutes
    { list = \bearer proof page relation query sort -> routePage settings bearer proof $ \env caller -> do
        provider (Auth.verifyCallerProof env.authority caller)
        let filters = do
              selected <- fromMaybe AnyRelation <$> parseFilter "relation" relation
              search <- parseFilter "q" query
              ordering <- fromMaybe SortUpdated <$> parseFilter "sort" sort
              when (maybe False (Text.any (== '\NUL')) search) (Left (invalidFilter "q" "A title query cannot contain a null character"))
              pure (selected, search, ordering)
        case filters of
          Left problem -> pure (Left problem)
          Right (selected, search, ordering) -> do
            let order = case ordering of
                  SortUpdated -> Store.ByUpdated
                  SortTitle -> Store.ByTitle
            visible <- visibleCollections env caller selected
            readPage env page summary (Store.listCollections order (Store.CollectionFilter visible search) page),
      suggestions = \bearer proof query relation limit -> route settings bearer proof $ \env caller -> do
        provider (Auth.verifyCallerProof env.authority caller)
        selected <- fromMaybe AnyRelation <$> traverse suggestionParam relation
        fragment <- Text.strip . fromMaybe "" <$> traverse suggestionParam query
        when (Text.length fragment > 200 || Text.any (== '\NUL') fragment) $
          throwError (failed Problems.badRequest "Use at most 200 characters and no null characters in q")
        count <- case limit of
          Nothing -> pure defaultSuggestionLimit
          Just (Right n) | n >= 1 && n <= maxSuggestionLimit -> pure n
          _ -> throwError (failed Problems.pageLimit "Supply a whole number from 1 to 20 for limit")
        visible <- visibleCollections env caller selected
        let search = if Text.null fragment then Nothing else Just fragment
        rows <- db env (Store.suggestCollections visible search (fromIntegral count + 1))
        let (results, extra) = splitAt count rows
        pure (CollectionSuggestions [CollectionSuggestion r.collection r.title r.owner | r <- results] (not (null extra))),
      collection = routes settings
    }
  where
    suggestionParam :: Either Text a -> Operation a
    suggestionParam = either (throwError . failed Problems.badRequest) pure

visibleCollections :: Management -> Auth.VerifiedCaller -> PublicationRelationFilter -> Operation (Set CollectionId)
visibleCollections env caller selected =
  provider (env.authority.lookupCollections (Auth.callerPrincipal caller) permission)
  where
    permission = case selected of
      AnyRelation -> Auth.View
      Granted -> Auth.ViewGranted
      Owned -> Auth.Own
      Managed -> Auth.Manage
      Editable -> Auth.Contribute

routes :: Maybe Management -> Text -> CollectionRoutes (AsServerT Handler)
routes settings raw =
  CollectionRoutes
    { create = \bearer proof key draft -> change bearer proof key (New draft),
      rename = \bearer proof key draft -> change bearer proof key (Rename draft),
      setRole = \bearer proof key request -> change bearer proof key (Role request),
      transfer = \bearer proof key request -> change bearer proof key (Transfer request),
      delete = \bearer proof key -> change bearer proof key Delete,
      detail = \bearer proof -> route settings bearer proof $ \env caller -> do
        c <- identifier raw
        row <- requireCollection env caller c Auth.View
        let capabilities = [(Auth.View, "view"), (Auth.Contribute, "contribute"), (Auth.Manage, "manage"), (Auth.Erase, "delete")]
        allowed <- provider (env.authority.checkMany (Auth.callerPrincipal caller) [(p, Auth.ExistingCollection c) | (p, _) <- capabilities])
        pure (CollectionDetail (summary row) [name | ((_, name), True) <- zip capabilities allowed]),
      listRoles = \role bearer proof page -> routePage settings bearer proof $ \env caller -> do
        c <- identifier raw
        _ <- requireCollection env caller c Auth.Manage
        requested <- either (const unavailable) pure role
        let relation = case requested of
              OwnerRole -> Auth.Owner
              ManagerRole -> Auth.Manager
              EditorRole -> Auth.Editor
              CommenterRole -> Auth.Commenter
              ViewerRole -> Auth.Viewer
        fmap (fmap (fmap (roleAssignment requested))) $ provider (env.authority.readCollectionRoles c relation page),
      activity = \bearer proof page -> routePage settings bearer proof $ \env caller -> do
        c <- identifier raw
        _ <- requireCollection env caller c Auth.Manage
        rows <- readPage env page id (Activity.readCollectionActivityPage c page)
        traverse (traverse activityEntry) rows
    }
  where
    change bearer proof key request = route settings bearer proof $ \env caller -> do
      c <- identifier raw
      op <- maybe (throwError (failed Problems.idempotencyKey "Supply an Idempotency-Key of 1 to 256 characters")) pure (key >>= Domain.operationKey)
      mutate env caller c (Domain.operationKeyText op) request

identifier :: Text -> Operation CollectionId
identifier = either (const (throwError (failed Problems.collectionId "Invalid collection identifier"))) pure . KindID.parseText @"col"

summary :: Store.CollectionRow -> CollectionSummary
summary r = CollectionSummary r.collection r.title r.description r.owner r.createdAt r.updatedAt r.publicationCount

unavailable :: Operation a
unavailable = throwError (failed Problems.collectionUnavailable "Collection unavailable")

requireCollection :: Management -> Auth.VerifiedCaller -> CollectionId -> Auth.Permission -> Operation Store.CollectionRow
requireCollection env caller c permission = do
  row <- db env (Store.readCollection c) >>= maybe unavailable pure
  let target = Auth.ExistingCollection c
  result <- liftIO (Auth.requirePermission env.authority True caller Auth.View target)
  case result of
    Left Auth.Denied -> unavailable
    _ -> provider (pure result)
  unless (permission == Auth.View) $ authorize env True caller permission target
  pure row

data Request = New CollectionDraft | Rename CollectionDraft | Role RoleRequest | Transfer TransferOwnership | Delete

requestInfo :: Request -> (Text, Value, Auth.Permission)
requestInfo = \case
  New d -> ("createCollection", toJSON d, Auth.Create)
  Rename d -> ("renameCollection", toJSON d, Auth.Manage)
  Role r -> ("setCollectionRole", toJSON r, Auth.Manage)
  Transfer t -> ("transferCollectionOwner", toJSON t, Auth.Erase)
  Delete -> ("deleteCollection", Null, Auth.Erase)

exclusive :: Management -> CollectionId -> Operation a -> Operation a
exclusive env c operation = ExceptT $ do
  result <- withCollectionFence env.publisher.database ExclusiveFence c (runExceptT operation)
  pure (either (const (Left (failed Problems.databaseUnavailable "Collection lock unavailable"))) id result)

mutate :: Management -> Auth.VerifiedCaller -> CollectionId -> Text -> Request -> Operation CollectionResult
mutate env caller c key request = do
  provider (Auth.verifyCallerProof env.authority caller)
  exclusive env c $ do
    prior <- db env (readCollectionIntent c author.principal key)
    case prior of
      Just (intent, result)
        | intent.fingerprint /= fingerprint -> throwError (failed Problems.operationKeyConflict "The key already identifies a different collection change")
        | otherwise -> maybe (apply env c intent) pure result
      Nothing -> do
        pending <- db env (pendingCollectionIntent c)
        (action, administrative) <- case request of
          New draft -> do
            authorize env True caller Auth.Create Auth.DeploymentPolicy
            existing <- db env (Store.collectionState c)
            when (isJust existing || isJust pending) (throwError (failed Problems.collectionExists "Collection identifier already reserved"))
            validate draft
            (owner, roles) <- case principal.kind of
              Auth.Person -> pure (principal.subject, [Auth.PutRelation principal.subject Auth.Owner])
              Auth.Agent (Auth.OwnedBy owner) -> pure (owner, [Auth.PutRelation owner Auth.Owner, Auth.PutRelation principal.subject Auth.Editor])
              Auth.Agent Auth.Unowned -> throwError (failed Problems.ownerRequired "An accountable owner is required")
              Auth.Agent Auth.OwnerUnavailable -> throwError (failed Problems.authorizationUnavailable "Could not resolve accountable owner")
            pure (CreateCollection draft.title draft.description (subjectText owner) (roles <> [Auth.LinkPolicy]), False)
          _ -> do
            case (request, pending) of
              (Delete, Just intent) | intent.action == DeleteCollection -> apply env c intent >> unavailable
              _ -> pure ()
            row <- requireCollection env caller c permission
            current <- case pending of
              Nothing -> pure row
              Just intent -> do
                _ <- apply env c intent
                when (intent.action == DeleteCollection) conflict
                requireCollection env caller c permission
            direct <- provider (env.authority.holdsDirectlyOn principal permission (Auth.ExistingCollection c))
            action <- prepare current request
            pure (action, not direct)
        let intent = CollectionIntent author.principal author.agentSession key fingerprint administrative action
        db env (reserveCollectionIntent c intent)
        apply env c intent
  where
    principal = Auth.callerPrincipal caller
    author = actor caller
    (name, payload, permission) = requestInfo request
    fingerprint = Manifest.digestText (Manifest.hashBytes (encode (c, author.principal, key, name, payload)))
    conflict = throwError (failed Problems.collectionConflict "Collection membership or deletion is pending")
    validate :: CollectionDraft -> Operation ()
    validate draft = when (Text.null (Text.strip draft.title)) (throwError (failed Problems.title "A collection title is required"))
    resolve eligibility who = provider (env.authority.resolveSubject eligibility who)
    prepare :: Store.CollectionRow -> Request -> Operation CollectionAction
    prepare row = \case
      New _ -> throwError (failed Problems.collectionExists "Collection identifier already reserved")
      Rename d -> validate d >> pure (RenameCollection d.title d.description)
      Role r -> do
        recipient <- resolve (if r.present then Auth.ActiveOnly else Auth.AnyLifecycle) r.principal
        let relation = case r.role of
              Manager -> Auth.Manager
              Editor -> Auth.Editor
              Commenter -> Auth.Commenter
              Viewer -> Auth.Viewer
        pure (ChangeCollectionRoles [(if r.present then Auth.PutRelation else Auth.RemoveRelation) recipient relation])
      Transfer t | t.owner == row.owner -> pure (TransferCollection Nothing [])
      Transfer t -> do
        old <- resolve Auth.AnyLifecycle row.owner
        new <- resolve Auth.ActiveOnly t.owner
        case new of
          Auth.AgentSubject _ -> throwError (failed Problems.owner "A collection owner must be a person or team")
          _ -> pure (TransferCollection (Just (subjectText new)) [Auth.PutRelation new Auth.Owner, Auth.RemoveRelation old Auth.Owner])
      Delete -> do
        pending <- db env (hasPendingMembership c)
        when pending conflict
        pure DeleteCollection

apply :: Management -> CollectionId -> CollectionIntent -> Operation CollectionResult
apply env c intent = do
  let change roles = unless (null roles) $ provider (env.authority.changeCollectionRelations c intent.fingerprint roles)
      release = do
        removed <- provider (env.authority.releaseCollectionMembers c)
        unless (null removed) release
  case intent.action of
    CreateCollection _ _ _ roles -> change roles
    RenameCollection _ _ -> pure ()
    ChangeCollectionRoles roles -> change roles
    TransferCollection _ roles -> change roles
    DeleteCollection -> release >> provider (env.authority.clearCollection c)
  now <- liftIO getCurrentTime
  db env (runTransaction (finishCollectionIntent c intent now))

activityEntry :: Activity.CollectionActivityRow -> Operation CollectionActivityEntry
activityEntry row = either (const (throwError (failed Problems.internalError "Invalid collection activity"))) pure (parseEither parse entry.details)
  where
    entry = row.entry
    parse = withObject "activity" $ \o ->
      CollectionActivityEntry (Text.pack (show row.activityId)) (CollectionActivityKindWire entry.kind) entry.recordedAt entry.actor entry.agentSession entry.administrative
        <$> o .:? "title"
        <*> (fmap (mapMaybe roleChange) <$> o .:? "changes")
        <*> o .:? "owner"
        <*> o .:? "publication"
    roleChange = \case
      Auth.PutRelation target role -> Just (view target role True)
      Auth.RemoveRelation target role -> Just (view target role False)
      _ -> Nothing
    view target role = RoleChangeView (subjectText target) (Text.toLower (Text.pack (show role)))

recoverCollectionDeletes :: Management -> IO ()
recoverCollectionDeletes env = do
  pending <- runExceptT (db env interruptedDeletes)
  case pending of
    Left _ -> report
    Right rows -> forM_ rows $ \(c, intent) -> do
      result <- runExceptT $ exclusive env c $ do
        current <- db env (pendingCollectionIntent c)
        when (current == Just intent) $ void (apply env c intent)
      either (const report) pure result
  where
    report = hPutStrLn stderr "Could not recover a collection deletion"
