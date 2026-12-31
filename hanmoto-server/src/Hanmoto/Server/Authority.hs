{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Server.Authority
  ( Authority (..),
    AuthorityFailure (..),
    Principal (..),
    PrincipalKind (..),
    AgentOwner (..),
    agentOwnerSubject,
    Eligibility (..),
    Permission (..),
    Resource (..),
    ForwardedProof (..),
    MemberAccess (..),
    Relation (..),
    RelationChange (..),
    Subject (..),
    VerifiedCaller,
    authenticateCaller,
    callerPrincipal,
    requirePermission,
    visiblePublicationsWith,
    verifyCallerProof,
    unavailableAuthority,
  )
where

import Control.Monad.Except (ExceptT (..), runExceptT, throwError)
import Data.Aeson (FromJSON, ToJSON)
import Data.Set (Set)
import Data.Text (Text)
import Data.Text qualified as Text
import GHC.Generics (Generic)
import Hanmoto.Publication.Identity (CollectionId, PublicationId, ShareId)
import Relay.Pagination (Connection, PageRequest)
import Relay.Pagination.Servant (RelayPageError)

data AuthorityFailure
  = InvalidCredentials
  | Denied
  | AccountableOwnerMissing
  | AuthorityUnavailable
  deriving stock (Eq, Show)

-- En subject resolved from the verified token's identity and session.
data Principal = Principal
  { subject :: !Subject,
    kind :: !PrincipalKind,
    session :: !(Maybe Text)
  }
  deriving stock (Eq, Show)

data Subject = PersonSubject !Text | AgentSubject !Text | TeamMembers !Text
  deriving stock (Eq, Ord, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

-- An agent's initial publication owner comes from the configured ownership policy.
data PrincipalKind = Person | Agent !AgentOwner
  deriving stock (Eq, Show)

-- | What the ownership source said about an agent's accountable owner. Only
-- creating a publication needs it, so an unreachable source fails creation
-- alone and leaves the agent's other requests working.
data AgentOwner
  = -- | The owner of every publication the agent creates.
    OwnedBy !Subject
  | -- | The source answered: the agent has no usable owner.
    Unowned
  | -- | The source could not be reached.
    OwnerUnavailable
  deriving stock (Eq, Show)

agentOwnerSubject :: AgentOwner -> Maybe Subject
agentOwnerSubject = \case
  OwnedBy subject -> Just subject
  _ -> Nothing

data Eligibility = ActiveOnly | AnyLifecycle
  deriving stock (Eq, Show)

-- | 'PublishInto' applies to a 'Project' and lets the caller associate a
-- publication with it. 'Index' applies to the 'DeploymentPolicy' and reads only
-- the association feed and resolver; 'ReadEvents' applies to it and reads only
-- the event feed. 'Enroll' applies to it and lets the caller enroll and check
-- deployment members. 'Contribute' applies only to a collection. Collections
-- also support 'View', 'Manage', 'Erase' and 'Own'. 'ViewGranted' lists
-- publications and collections visible through ordinary roles.
data Permission = Create | Administer | View | ViewGranted | ViewHistory | Publish | Manage | Own | Erase | ShareInternal | ShareExternal | PublishInto | Index | ReadEvents | Enroll | Contribute
  deriving stock (Eq, Ord, Show)

-- | A 'Project' carries the canonical Mori project identity, such as @mori://shinzui/kikan@.
data Resource = NewPublication !PublicationId | ExistingPublication !PublicationId | ExistingCollection !CollectionId | DeploymentPolicy | Project !Text
  deriving stock (Eq, Show)

data ForwardedProof = InScope | OutsideScope
  deriving stock (Eq, Show)

-- | How a subject holds deployment access. 'access' is the decision sign-in makes.
data MemberAccess = MemberAccess
  { access :: !Bool,
    direct :: !Bool,
    viaTeam :: !Bool
  }
  deriving stock (Eq, Show)

data Relation = Owner | Manager | Editor | Commenter | Viewer
  deriving stock (Eq, Ord, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

data RelationChange = PutRelation !Subject !Relation | RemoveRelation !Subject !Relation | LinkPolicy | JoinCollection !CollectionId | LeaveCollection !CollectionId
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

-- Implementations bind the audience to Hanmoto, accept configured schema hashes,
-- and verify issuer, expiry, revocation, subject and scope before accepting proof.
-- OutsideScope is returned only for a valid proof bound to the authenticated caller.
data Authority = Authority
  { authenticate :: !(Text -> IO (Either AuthorityFailure Principal)),
    verifyProof :: !(Principal -> Text -> Maybe (Permission, Resource) -> IO (Either AuthorityFailure ForwardedProof)),
    check :: !(Principal -> Permission -> Resource -> IO (Either AuthorityFailure ())),
    checkMany :: !(Principal -> [(Permission, Resource)] -> IO (Either AuthorityFailure [Bool])),
    lookup :: !(Principal -> Permission -> IO (Either AuthorityFailure (Set PublicationId))),
    lookupCollections :: !(Principal -> Permission -> IO (Either AuthorityFailure (Set CollectionId))),
    changeCollectionRelations :: !(CollectionId -> Text -> [RelationChange] -> IO (Either AuthorityFailure ())),
    readCollectionRoles :: !(CollectionId -> Relation -> PageRequest -> IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))),
    releaseCollectionMembers :: !(CollectionId -> IO (Either AuthorityFailure [PublicationId])),
    clearCollection :: !(CollectionId -> IO (Either AuthorityFailure ())),
    resolveSubject :: !(Eligibility -> Text -> IO (Either AuthorityFailure Subject)),
    -- A mutation key identifies one atomic batch of idempotent tuple updates.
    changeRelations :: !(PublicationId -> Text -> [RelationChange] -> IO (Either AuthorityFailure ())),
    holdsDirectlyOn :: !(Principal -> Permission -> Resource -> IO (Either AuthorityFailure Bool)),
    holdsDirectly :: !(Principal -> Permission -> PublicationId -> IO (Either AuthorityFailure Bool)),
    readAdministrators :: !(PageRequest -> IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))),
    readRoles :: !(PublicationId -> Relation -> PageRequest -> IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))),
    linkPolicies :: !([PublicationId] -> IO (Either AuthorityFailure ())),
    checkShare :: !(PublicationId -> ShareId -> IO (Either AuthorityFailure ())),
    changeShare :: !(PublicationId -> ShareId -> Bool -> IO (Either AuthorityFailure ())),
    -- One result per subject, in order, all from one consistent snapshot. En reports a
    -- permission its schema lacks as a denial here, so call this only after 'check' has
    -- allowed 'Enroll', which fails on such a schema.
    readMemberAccess :: !([Subject] -> IO (Either AuthorityFailure [MemberAccess])),
    -- Ensure each subject has a direct membership. Repeating it changes nothing.
    enrollMembers :: !([Subject] -> IO (Either AuthorityFailure ()))
  }

data VerifiedCaller = VerifiedCaller
  { principal :: !Principal,
    proof :: !(Maybe Text)
  }

callerPrincipal :: VerifiedCaller -> Principal
callerPrincipal caller = caller.principal

authenticateCaller :: Authority -> Maybe Text -> Maybe Text -> IO (Either AuthorityFailure VerifiedCaller)
authenticateCaller authority header proof = runExceptT $ do
  token <- case header >>= Text.stripPrefix "Bearer " of
    Just token | not (Text.null token) && not (Text.any (<= ' ') token) -> pure token
    _ -> throwError InvalidCredentials
  principal <- ExceptT (authority.authenticate token)
  case (principal.subject, principal.kind, principal.session) of
    (PersonSubject _, Person, _) -> pure (VerifiedCaller principal proof)
    (AgentSubject _, Agent _, Just _) -> pure (VerifiedCaller principal proof)
    _ -> throwError InvalidCredentials

requirePermission :: Authority -> Bool -> VerifiedCaller -> Permission -> Resource -> IO (Either AuthorityFailure ())
requirePermission authority fresh caller permission resource = runExceptT $ do
  verified <- case caller.proof of
    Nothing -> pure OutsideScope
    Just proof -> ExceptT (authority.verifyProof caller.principal proof (Just (permission, resource)))
  case verified of
    InScope | not fresh -> pure ()
    _ -> ExceptT (authority.check caller.principal permission resource)

verifyCallerProof :: Authority -> VerifiedCaller -> IO (Either AuthorityFailure ())
verifyCallerProof authority caller =
  case caller.proof of
    Nothing -> pure (Right ())
    Just proof -> fmap (fmap (const ())) (authority.verifyProof caller.principal proof Nothing)

visiblePublicationsWith :: Authority -> VerifiedCaller -> Permission -> IO (Either AuthorityFailure (Set PublicationId))
visiblePublicationsWith authority caller permission = runExceptT $ do
  ExceptT (verifyCallerProof authority caller)
  ExceptT (authority.lookup caller.principal permission)

unavailableAuthority :: Authority
unavailableAuthority =
  Authority
    { authenticate = \_ -> unavailable,
      verifyProof = \_ _ _ -> unavailable,
      check = \_ _ _ -> unavailable,
      checkMany = \_ _ -> unavailable,
      lookup = \_ _ -> unavailable,
      lookupCollections = \_ _ -> unavailable,
      changeCollectionRelations = \_ _ _ -> unavailable,
      readCollectionRoles = \_ _ _ -> unavailable,
      releaseCollectionMembers = \_ -> unavailable,
      clearCollection = \_ -> unavailable,
      resolveSubject = \_ _ -> unavailable,
      changeRelations = \_ _ _ -> unavailable,
      holdsDirectlyOn = \_ _ _ -> unavailable,
      holdsDirectly = \_ _ _ -> unavailable,
      readAdministrators = const unavailable,
      readRoles = \_ _ _ -> unavailable,
      linkPolicies = const unavailable,
      checkShare = \_ _ -> unavailable,
      changeShare = \_ _ _ -> unavailable,
      readMemberAccess = const unavailable,
      enrollMembers = const unavailable
    }
  where
    unavailable :: IO (Either AuthorityFailure a)
    unavailable = pure (Left AuthorityUnavailable)
