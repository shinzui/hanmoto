---
id: 11
slug: list-collaborators-share-links-and-labels
title: "List collaborators, share links and labels"
kind: exec-plan
created_at: 2026-11-27T08:34:08Z
intention: "intention_01m8e23er9ede98bn24rhqtb3b"
master_plan: "docs/masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md"
provenance:
  created_by:
    model: "claude-opus-5-5"
    harness: "claude-code"
    at: 2026-11-27T08:34:08Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-27T14:33:43Z
      mode: "implement"
      note: "Implement and validate collaborator, share-link and label pages"
---

# List collaborators, share links and labels

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A UI that manages a publication must show three lists the API cannot serve today: who holds a role on the publication, which guest share links exist, and which labels point at which revisions. Today a manager can grant a role (`PUT /v1/publications/{publication}/roles`), create and revoke a share (`POST` and `DELETE /v1/publications/{publication}/shares`), and read one label by name (`GET /v1/publications/{publication}/labels/{label}`). There is no way to read the current set of any of them. After this plan, three read routes exist:

- `GET /v1/publications/{publication}/roles/{role}` returns a page of the subjects holding one role (`owner`, `manager`, `editor`, `commenter` or `viewer`). A UI builds its "people with access" panel by reading the five roles. Each entry carries the same subject identifier that `PUT /roles` accepts, so the UI can remove or change an entry it lists.
- `GET /v1/publications/{publication}/shares` returns a page of share links, newest first. Each link has its audience, pinned revision or follow-current choice, note, creator, creation and expiry times, and status (`active`, `revoked` or `expired`). It never includes the secret token or its digest.
- `GET /v1/publications/{publication}/labels` returns a page of labels in name order, each with the revision ID and sequence number it points to.

All three are Relay connections: a JSON object with `edges` (each holding a `node` and an opaque `cursor`) and `pageInfo`. They are paged with the query parameters `first`, `after`, `last` and `before`, as the fleet's Relay standard requires (mori://shinzui/haskell-jitsurei/docs/api-relay-pagination). Errors are `application/problem+json` documents, except that an invalid pagination or filter argument answers the Relay standard's `RelayPageError`. You can see it working by starting the server and calling these routes with a manager's bearer token, or by running the server's management test suite. That suite walks every page in both directions and proves no entry is skipped or repeated.


## Progress

- [x] 2026-11-27, M1. The management fixture walked 25 viewers plus a team in both directions and exercised denial and revocation. Real En passed conformance at page sizes 1, 7 and 20 with 45 viewers, a team and separate guest relationships.
- [x] 2026-11-27, M2. PostgreSQL pagination crossed tied share activation times, filtered active, expired and revoked rows, and excluded pending rows. The live share Hurl recipe checked the Relay error and public response shape.
- [x] 2026-11-27, M3. PostgreSQL label paging passed in name order with withdrawn revisions excluded. OpenAPI conformance and regeneration checks passed. The collaborator, share and label Hurl recipes passed against real Shomei and En.


## Surprises & Discoveries

On 2026-11-27, plan research found that En's `POST /v1/relationships/query` filters by one `relation` value at most. It cannot exclude the `guest` relation (share-link tuples) or the `policy` relation that [EP-13](13-administer-every-publication-through-an-inherited-en-policy.md) adds while returning all five roles in one page. Filtering in Hanmoto after En pages would leave short or empty pages that still claim a next page. That breaks the Relay "boundary honesty" invariant described under Validation and Acceptance. This finding is why the route takes the role as a path segment (see the Decision Log).

The same research found that `hanmoto.share_links` (created by `hanmoto-migrations/migrations/application/0006-guest-shares.sql`) has no creation or revocation timestamp. Both are recorded only in `hanmoto.share_facts.recorded_at`, so this plan adds the columns.


An erased publication can contain a revoked share reservation that never activated. The migration preserves its missing creation time and the listing requires an activation time. For previously activated links erased without a revocation fact, the migration uses the publication’s erasure timestamp when available and otherwise uses the retained expiry.

## Decision Log

- Decision: Serve collaborators as `GET /v1/publications/{publication}/roles/{role}`, with the role as a typed path segment, instead of a single `GET /roles` over every role.
  Rationale: En's relationship query filters by at most one relation. A per-role request is a pure pass-through, excludes `guest` and `policy` tuples by construction, and keeps En's page sizes and continuation flags honest. A path segment, unlike a query parameter, rejects an unknown role through the not-found problem document. That keeps the route to one 400 body, the `RelayPageError`, as the Relay standard requires. A UI makes five small requests, one per role.
  Date: 2026-11-27.

- Decision: The roles listing delegates pagination to En. Hanmoto maps the validated `PageRequest` onto En's `first`, `after`, `last` and `before` and returns En's per-edge cursors unchanged as its own opaque cursors. It does not run a `SortSpec` keyset query in Hanmoto's database.
  Rationale: Role tuples live only in En, which ADR 005 makes the single source of authorization truth. En's route is itself a `RelayPage 20 100` endpoint with a total keyset order: snapshot token, then tuple ID (see `en-postgres/src/En/Postgres/TupleStore.hs` in mori://shinzui/en, `relationshipSortSpec`). A Hanmoto-side copy of the tuples would need a backfill and could drift from En. The conformance test still runs against a real En. This is a recorded deviation from the Relay standard's "execute a `SortSpec` keyset query" rule.
  Date: 2026-11-27.

- Decision: Return a share link's `createdAt` as the activation time, the moment the link became usable, and exclude `pending` links from the listing.
  Rationale: A pending link has no URL anyone holds yet ([ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md)). Activation is when `hanmoto.share_facts` records `created`, so existing rows can be backfilled exactly from that fact.
  Date: 2026-11-27.

- Decision: Hide labels whose target revision is withdrawn, and answer every listing on an archived or erased publication with the same 404 `publication_unavailable` as the existing revision reads.
  Rationale: `authorizedRevision` in `hanmoto-server/src/Hanmoto/Server/Management.hs` already hides withdrawn revisions and non-active publications. A label listing must not reveal what a label lookup would refuse.
  Date: 2026-11-27.


## Outcomes & Retrospective

Management clients can load the three related resource panels through Relay pages. Role listing delegates cursors to En, share listing excludes link credentials, and labels point only to available revisions. [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md) records these decisions.


## Context and Orientation

Hanmoto is a service that publishes HTML files as immutable, numbered revisions of a "publication" and controls who may see them. It is a Haskell project split into six Cabal packages at the repository root. Three matter here. `hanmoto-api` holds the HTTP contract as Servant types. `hanmoto-server` holds the handlers and the adapters that call other services. `hanmoto-core` holds the domain, the PostgreSQL store and the generated event-sourcing code. `hanmoto-migrations` holds numbered SQL files. Servant is the Haskell library that describes an HTTP API as a type, serves it and derives a typed client from the same type.

The management routes are declared in `hanmoto-api/src/Hanmoto/Api/Publication.hs`. `ManagementRoutes` has a `list` field and a `publication` field that mounts `PublicationRoutes` under `/v1/publications/{publication}`. `PublicationRoutes` is a record with one field per operation, using Servant's `NamedRoutes` style. Each operation ends in a `MultiVerb`, a Servant combinator whose type lists every status the operation can answer. The shared list of error statuses is `Responses` in `hanmoto-api/src/Hanmoto/Api/Result.hs`, and the handler result type is `Outcome`. The handlers live in `hanmoto-server/src/Hanmoto/Server/Management.hs`: `publicationServer` builds the `PublicationRoutes` record. Its local helpers `readRoute`, `write` and `route` authenticate the caller, ask the authority for permission, and turn the internal `Failure` type into a problem document with `failureResponse`. The fixed problem codes this plan reuses are `invalid_credentials` (401), `permission_denied` (403), `publication_unavailable` (404) and `authorization_unavailable` or `database_unavailable` (503).

Authorization is decided by En, a separate relationship-based authorization service. En stores tuples of the form "object `publication:pub_x` has relation `owner` to subject `person:user_y`". Its schema, `config/publication.en`, derives permissions from those relations. For example, `can_manage = owner | manager` and `can_share_internal = owner | manager`. In Hanmoto, `hanmoto-server/src/Hanmoto/Server/Authority.hs` defines an `Authority` record of functions (`check`, `lookup`, `changeRelations` and others). `hanmoto-server/src/Hanmoto/Server/En.hs` implements it over En's HTTP API through `enPost` and `postProvider` from `hanmoto-server/src/Hanmoto/Server/ProviderHttp.hs`. Today `postProvider` always sends an empty query string and treats every non-200 reply as `AuthorityUnavailable`. The Haskell subject type is `Subject = PersonSubject | AgentSubject | TeamMembers`. `subjectWire` in `En.hs` renders it as En's wire form, and `parseSubject` in `En.hs` parses the text a caller sends in `RoleRequest.principal`. A person is `user_<typeid>`, an agent `agent:user_<typeid>` and a team `team:<name>`.

En's relationship read is `POST /v1/relationships/query`, defined in `en-servant/src/En/Tuple/Api.hs` of mori://shinzui/en. The request body `ReadRelationshipsRequestWire` has a `consistency` (Hanmoto always sends `{"mode": "fullyConsistent"}`, as `fullyConsistent` in `En.hs` does) and a `filter` (`RelationshipFilterWire`). The filter has optional `objectType`, `objectId`, `relation`, `subjectType`, `subjectId`, `subjectRelation` and `caveatName`, and an absent key means no constraint. Pagination is En's own `RelayPage 20 100`: query parameters `first`, `after`, `last` and `before`. A 200 reply is a `Connection` of `TupleWire` values, each with `object`, `relation`, `subject` and an optional `caveat`. A 400 reply is a `RelayPageError`, and 412, 422, 500 and 503 replies are problem documents. En orders the rows by snapshot token, then by an internal tuple ID. Hanmoto cannot see that order, so tests take a single full walk as the canonical order.

Share links are stored in `hanmoto.share_links`, created by `hanmoto-migrations/migrations/application/0006-guest-shares.sql`. Its columns are `share_id`, `publication_id`, `creator`, `operation_key`, `request_digest`, `token_digest`, `revision_id` (null means the link follows the current revision), `audience` (`Internal` or `External`), `note`, `expires_at` and `status` (`pending`, `active` or `revoked`). Facts are appended to `hanmoto.share_facts` with `kind` `created` or `revoked` and a `recorded_at` time. `hanmoto-server/src/Hanmoto/Server/ShareStore.hs` holds the SQL. `reserveShare` inserts a pending row, `activateShare` marks it active and appends the `created` fact, and `revokeShare` marks it revoked, clears `token_digest` and `note`, and appends the `revoked` fact. Erasure in `writePrivateData` (`hanmoto-core/src/Hanmoto/Publication/Store.hs`) revokes every link of the publication and clears its digests and notes.

Labels are stored in two places. The publication projection row `hanmoto.publication_state.state` is JSON whose `labels` object maps a label ID to a revision ID, and whose `revisions` object maps a revision ID to a revision record with `sequence` and `withdrawnAt` (see `PublicationState` and `lookupRevision` in `hanmoto-core/src/Hanmoto/Publication/Revision.hs`). The human label name lives in the erasable table `hanmoto.label_names(publication_id, label_name, label_id)`, with primary key `(publication_id, label_name)`. `resolveRevision` in `Store.hs` shows how a name is joined to the state. `writePrivateData` deletes `label_names` rows on erasure.

Migrations are numbered SQL files in `hanmoto-migrations/migrations/application/`, listed in order in the `manifest` file there. Application tables live in the `hanmoto` schema.

Relevant ADRs. [ADR 005](../adr/005-gate-management-on-publication-authority.md) makes En the only decision point. Every read asks En for permission against the publication and action before loading anything, and only the management workload holds the En credential. This plan therefore checks permission before each query and reads role holders from En rather than from a local copy. [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) keeps label names, notes and similar descriptive values in removable PostgreSQL rows that erasure deletes, so the label listing reads `hanmoto.label_names` and stops returning names after erasure. [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) defines the share lifecycle (reserve as pending, confirm the En relationship, activate, and revoke locally before removing the relationship). It also makes clear that only the digest of a token is stored and that the token is shown once, which is why the listing never returns a URL. [ADR 001](../adr/001-compose-one-postgresql-migration-plan.md) governs the new migration. No cross-repository ADR bears on this work beyond those cited in the parent MasterPlan.

Prerequisites from other plans. This plan has a hard dependency on [EP-10](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) milestone M1, which delivers four things:

- the `relay-pagination`, `relay-pagination-servant` and `relay-pagination-hasql` library dependencies, plus `relay-pagination-conformance` for tests, at the version EP-10 pins;
- the module `hanmoto-api/src/Hanmoto/Api/Page.hs`, with a `PageResponses` type alias and a hand-written `AsUnion` over 200 `Connection a`, 400 `RelayPageError` and the 401, 403, 404 and 503 problem arms;
- the single `import Relay.Pagination.Servant.OpenApi` in `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`;
- a working conformance-test pattern in `hanmoto-server/test/ManagementTest.hs`.

Confirm these exist before starting, and use exactly the names EP-10 chose if they differ from these. This plan also relies on [EP-9](9-conform-the-management-api-to-the-fleet-http-standards.md), whose M1 is a prerequisite of EP-10 M1 and is therefore already in place. EP-9 supplies the problem catalog in `Result.hs` (add new codes there, never build a `Problem` by hand), the OpenAPI conformance test with its served-path list in `hanmoto-api/test/OpenApiTest.hs`, and the Hurl workspace `hurl-workbench.dhall` with its `tests/api/` layout and credential variables. If EP-9's M2 or M3 has not landed yet, add this plan's paths and fragments when it does. [EP-12](12-record-and-serve-publication-activity.md) will hook activity recording into `ShareStore.activateShare` and `revokeShare`. Keep those functions' signatures stable, and add the timestamp writes inside their existing SQL.

A Relay "connection" here is the JSON object `{"edges": [{"node": ..., "cursor": "..."}], "pageInfo": {"hasNextPage": ..., "hasPreviousPage": ..., "startCursor": ..., "endCursor": ...}}` produced by `Relay.Pagination.Connection`. A "cursor" is an opaque base64url string a client passes back as `after` or `before`. A `PageRequest` (from `Relay.Pagination.Request`) is the validated form of the four query parameters: `pageSize`, `direction` (`Forward` or `Backward`) and an optional `cursor`. "Keyset pagination" means each page continues from the sort-key values of the last row seen, not from a row offset.


## Plan of Work

The work adds three fields to `PublicationRoutes`, three handler cases to `publicationServer`, one authority function, one En adapter call, one share query, one label query and one migration. New DTOs go in a new module `hanmoto-api/src/Hanmoto/Api/Publication/Access.hs`, re-exported from `Hanmoto.Api.Publication`. Add the module to `exposed-modules` in `hanmoto-api/hanmoto-api.cabal`. The DTOs are:

```haskell
data RoleName = OwnerRole | ManagerRole | EditorRole | CommenterRole | ViewerRole
-- FromHttpApiData / ToHttpApiData / ToParamSchema / ToJSON: "owner" | "manager" | "editor" | "commenter" | "viewer"

data SubjectKind = PersonKind | AgentKind | TeamKind          -- JSON "person" | "agent" | "team"

data RoleAssignment = RoleAssignment
  { subject :: !Text,          -- exactly what PUT /roles accepts as "principal"
    subjectKind :: !SubjectKind,
    role :: !RoleName
  }

data ShareStatus = ShareActive | ShareRevoked | ShareExpired  -- JSON "active" | "revoked" | "expired"

data ShareView = ShareView
  { share :: !Text, audience :: !ShareAudience, revision :: !(Maybe Text),
    followCurrent :: !Bool, note :: !(Maybe Text), creator :: !Text,
    createdAt :: !UTCTime, expiresAt :: !UTCTime, status :: !ShareStatus,
    revokedAt :: !(Maybe UTCTime) }

data LabelView = LabelView { label :: !Text, revision :: !Text, sequence :: !Int64 }
```

Each type gets `ToJSON`, `FromJSON` and `ToSchema` instances that share one aeson `Options` value, so the codec and the schema agree. Optional fields are omitted when absent, using the same `omitNothingFields` convention as the existing `omitAbsent` in `Publication.hs`. `ShareAudience` already exists in `Publication.hs`. Reuse it.

### Milestone 1: collaborators from En

At the end of this milestone, `GET /v1/publications/{publication}/roles/{role}` answers a page of `RoleAssignment`s. Add this field to `PublicationRoutes`:

```haskell
roles :: mode :- "roles" :> Capture "role" RoleName :> Credentials (RelayPage 20 100 :> MultiVerb 'GET '[JSON, ProblemJson] (PageResponses "Holders of one role" RoleAssignment) (PageOutcome RoleAssignment)),
```

Use whatever result type and response alias `Hanmoto.Api.Page` defines in place of `PageOutcome` and `PageResponses`. `RoleName`'s `FromHttpApiData` rejects any other text, so an unknown role falls through to the not-found problem document. The existing `setRole` field is a `PUT` on `"roles"` without a capture, so the two do not collide. Still add a dispatch test, because a literal and a capture share the `roles` prefix (see Validation).

In `Authority.hs`, add a field:

```haskell
readRoles :: !(PublicationId -> Relation -> PageRequest -> IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))),
```

Set it to `\_ _ _ -> unavailable` in `unavailableAuthority`. This puts `relay-pagination` and `relay-pagination-servant` in the `hanmoto-server` library's `build-depends` if EP-10 has not already added them.

In `ProviderHttp.hs`, add a sibling of `postProvider`, for example `queryProvider`. It takes a rendered query string and returns a 200 body as `Right (Right value)`, a 400 body decoded as `RelayPageError` as `Right (Left err)`, and every other outcome as `Left AuthorityUnavailable`. Keep the size limit, timeout and no-redirect settings. Leave `postProvider` unchanged.

In `En.hs`, implement `readRoles` inside `bindEn`. Map the `PageRequest` to query parameters:

| Request | Query parameters |
|---|---|
| `Forward` with a cursor | `first=n&after=c` |
| `Forward` without a cursor | `first=n` |
| `Backward` with a cursor | `last=n&before=c` |
| `Backward` without a cursor | `last=n` |

Render the cursor with `cursorToText`. POST this body:

```json
{"consistency": {"mode": "fullyConsistent"}, "filter": {"objectType": "publication", "objectId": "<pub id>", "relation": "<owner|manager|editor|commenter|viewer>"}}
```

Decode the reply as a `Connection Value` with relay's `FromJSON`. Map each `TupleWire` subject back to a Hanmoto `Subject`, keeping each edge's cursor:

- `{"kind": "id", "objectType": "person", ...}` becomes `PersonSubject objectId`.
- `{"kind": "id", "objectType": "agent", ...}` becomes `AgentSubject objectId`.
- `{"kind": "set", "objectType": "team", "relation": "member", ...}` becomes `TeamMembers`, using whatever identifier form `subjectWire` writes for teams.

The mapping must be the exact inverse of `subjectWire`. Any other subject shape is impossible under `config/publication.en`, which admits only `person`, `agent` and `team#member` for the five roles. Treat it as `AuthorityUnavailable` rather than silently dropping it, because dropping a row would leave a short page whose flags no longer match. Ignore any `caveat`. Hanmoto never writes caveated role tuples. Map an En `RelayPageError` (for example `invalid_cursor` from a cursor minted for another sort order) straight through as the route's 400.

In `Management.hs`, add the `roles` case to `publicationServer`. It parses the publication, authorizes `Auth.Manage` against `Auth.ExistingPublication` with `fresh = False`, and requires the publication to be active (reuse `publicationState`, and answer `Hidden` unless the status is `Domain.Active`). It then calls `environment.authority.readRoles`. It maps each `Subject` to a `RoleAssignment` whose `subject` is `subjectText` of the subject and whose `subjectKind` follows the constructor. The role is the requested one. Authorization comes before any En relationship read, so a non-manager learns nothing.

The test fixture authority in `hanmoto-server/test/ManagementTest.hs` (the `Auth.Authority { ... }` record near line 84) gains a `readRoles` that serves the tuples written through its `changeRelations` from an in-memory list. It honors En's contract: a stable order, opaque per-edge cursors, `hasNextPage` and `hasPreviousPage`. Real-En completeness is proved in `hanmoto-server/test/EnAcceptance.hs`.

### Milestone 2: share links from PostgreSQL

At the end of this milestone, `GET /v1/publications/{publication}/shares` answers a page of `ShareView`s, newest first. First add the next free migration file, for example `hanmoto-migrations/migrations/application/0008-share-link-times.sql`, using whatever number follows the highest file present when you write it. Append its name to `manifest`. The migration:

```sql
ALTER TABLE hanmoto.share_links ADD COLUMN created_at timestamptz, ADD COLUMN revoked_at timestamptz;

UPDATE hanmoto.share_links AS s SET created_at = f.recorded_at
FROM hanmoto.share_facts AS f WHERE f.share_id = s.share_id AND f.kind = 'created';

UPDATE hanmoto.share_links AS s SET revoked_at = f.recorded_at
FROM hanmoto.share_facts AS f WHERE f.share_id = s.share_id AND f.kind = 'revoked';

ALTER TABLE hanmoto.share_links
  ADD CONSTRAINT share_links_created_when_visible CHECK (status = 'pending' OR created_at IS NOT NULL);

CREATE INDEX share_links_listing ON hanmoto.share_links (publication_id, created_at DESC, share_id ASC)
  WHERE status <> 'pending';
```

A link revoked by erasure has no `revoked` fact. Check before relying on the constraint: `writePrivateData` updates status directly. Make the erasure statement in `Store.hs` also set `revoked_at = now()` where it is null, and backfill those rows in the migration with their publication's erasure time if available, otherwise with `expires_at`. Record the choice in the Decision Log. Then change `activateShare` in `ShareStore.hs` to set `created_at` to the same instant it records in the fact, and `revokeShare` to set `revoked_at`. Both stay within their existing single statements, and their Haskell signatures do not change.

Add `listShares` to `ShareStore.hs`. It uses `relay-pagination-hasql`'s `paginate` with this sort spec:

```haskell
shareSort :: SortSpec ShareRow
shareSort = SortSpec (KeyColumn "created_at" Desc (.createdAt) timestamptzKey :| [KeyColumn "share_id" Asc (.share) textKey])
```

The base query selects from `hanmoto.share_links` where `publication_id` is the requested one and `status <> 'pending'`, and applies the status filter. `active` means `status = 'active' AND expires_at > now`, `expired` means `status = 'active' AND expires_at <= now`, `revoked` means `status = 'revoked'`, and the default `any` applies no extra condition. Pass `now` as a typed parameter from the handler's clock, never `now()` inside the cursor predicate. Compute the reported `status` with the same rule. Never select `token_digest`, `request_digest` or `operation_key`. `followCurrent` is `revision_id IS NULL`.

Add the route field:

```haskell
listShares :: mode :- "shares" :> Credentials (QueryParam' '[Optional, Lenient] "status" ShareStatusFilter :> RelayPage 20 100 :> MultiVerb 'GET '[JSON, ProblemJson] (PageResponses "Share links" ShareView) (PageOutcome ShareView)),
```

The `status` parameter is `Lenient`, so the handler sees a parse failure instead of servant answering a plain problem 400. The handler turns it into the route's single 400 body: a `RelayPageError` with `code = "invalid_filter"`, `parameter = Just "status"` and `retryable = False`. If EP-10's `Page.hs` already defines a helper for filter rejection, use it instead, so every paginated route words this error the same way. The handler authorizes `Auth.ShareInternal` (owner or manager), requires an active publication, and maps a `CursorError` from `paginate` to `invalid_cursor` on `after` or `before`, as the Relay standard describes.

### Milestone 3: labels, contract artifacts and ADR

At the end of this milestone, `GET /v1/publications/{publication}/labels` answers a page of `LabelView`s in name order. Add `readLabelPage` to `hanmoto-core/src/Hanmoto/Publication/Store.hs`. It uses one sort column, `KeyColumn "label_name" Asc (.label) textKey`, which is unique within one publication because of the primary key. The base query is:

```sql
SELECT l.label_name, h.state->'labels'->>l.label_id AS revision_id,
       (h.state->'revisions'->(h.state->'labels'->>l.label_id)->>'sequence')::int8 AS sequence
FROM hanmoto.label_names l JOIN hanmoto.publication_state h USING (publication_id)
WHERE l.publication_id = $1
  AND h.state->'labels' ? l.label_id
  AND h.state->'revisions'->(h.state->'labels'->>l.label_id)->>'withdrawnAt' IS NULL
```

The primary-key index `(publication_id, label_name)` already serves this order, so no index is needed. Add a route field `listLabels :: mode :- "labels" :> Credentials (RelayPage 20 100 :> MultiVerb 'GET ...)`. It sits beside the existing `labelled` and `setLabel` fields, which capture `{label}`, and the shorter path does not collide with them. Its handler authorizes `Auth.View`, because the specification lets viewers see the current and labelled revisions, and requires an active publication.

Finish the contract. Add the three new paths and methods to the served-path list in `hanmoto-api/test/OpenApiTest.hs`, and add them by name to that file's Relay exemption from the problem-media check. Add `validateToJSON` cases for `RoleAssignment`, `ShareView` and `LabelView`. Regenerate `docs/openapi.json` with `just openapi`. Add Hurl fragments for each new family, register each as a fragment with a workflow and recipe in `hurl-workbench.dhall`, and mark the authenticated recipes as needing credentials using the convention EP-9 set:

- `tests/api/collaborators.hurl`
- `tests/api/shares.hurl`
- `tests/api/labels.hurl`

Write `docs/adr/NNN-list-role-holders-from-en-with-delegated-pagination.md`, where `NNN` is the next free number in `docs/adr/` and the plain format of the existing ADRs (title, status, context, decision, consequences). It records that role holders are listed from En per role, that pagination and cursors are delegated to En, that guest and policy tuples are excluded by construction, and that display names are out of scope. Update `docs/user/publication-api.md` with one paragraph naming the three listings.


## Concrete Steps

Run every command from the repository root `/Users/shinzui/Keikaku/bokuno/hanmoto` inside the development shell (`nix develop`). First confirm the EP-10 prerequisites:

```bash
test -f hanmoto-api/src/Hanmoto/Api/Page.hs && grep -n "relay-pagination" hanmoto-api/hanmoto-api.cabal hanmoto-server/hanmoto-server.cabal hanmoto-core/hanmoto-core.cabal
```

If the file or dependencies are missing, stop. EP-10 M1 is not accepted.

After each milestone's code changes, build and run the in-process suites. The management suite creates a scratch PostgreSQL database through `withHanmotoSuite`, so it needs the shell's PostgreSQL running (`just` process-compose or an existing local server):

```bash
cabal build all
just management-test
cabal test hanmoto-api:hanmoto-api-openapi
```

Expected tail of the management run:

```text
All 1 tests passed (...)
```

Run the real-En walk only against a dedicated En deployment with `config/publication.en` loaded, such as the disposable standalone stack used by `tests/acceptance/standalone-management.py`:

```bash
HANMOTO_TEST_EN_URL=http://127.0.0.1:<en-port> HANMOTO_TEST_EN_KEY=<management key> just management-test
```

Expected:

```text
standalone authority against En: OK
```

Regenerate and check the contract after M3:

```bash
just openapi
just openapi-check
git diff --stat docs/openapi.json
```

`just openapi-check` prints nothing and exits 0. Then run the Hurl suites against a running server. The unauthenticated blocks need only `base_url`. The authenticated blocks need the token and publication variables named in `tests/api/README.md`:

```bash
just api-validate
just api-test http://127.0.0.1:8080
```

A quick manual check against a running standalone server (`TOKEN` is a manager's Shomei access token, `PUB` a publication ID):

```bash
curl -s -H "Authorization: Bearer $TOKEN" "http://127.0.0.1:8080/v1/publications/$PUB/roles/owner?first=5" | jq '.edges[].node'
```

Expected shape:

```json
{"subject": "user_01...", "subjectKind": "person", "role": "owner"}
```


## Validation and Acceptance

Milestone 1 is accepted when the following hold.

- In `hanmoto-server/test/ManagementTest.hs`, an owner who granted a manager, an editor and 25 viewers reads `GET .../roles/viewer?first=10`. Walking `after` collects all 25 viewers exactly once with `hasNextPage` false on the last page, and `last=10` with `before` walks back to the same set. A share link created on that publication appears in no role page.
- A viewer calling the route receives 403 `permission_denied` as `application/problem+json`. A missing bearer receives 401 `invalid_credentials`. `GET .../roles/admin` receives 404 (the dispatch test). `GET .../roles/owner` reaches the roles handler and not `setRole`, shown by a 200 connection body.
- Each listed `subject` is accepted unchanged by `PUT .../roles` with `present = false`, and removing it makes it disappear from the next listing. This proves the subject round-trips for a person and an agent, and for a team if the fixture supports teams.
- `EnAcceptance.exerciseEn` seeds 45 `viewer` tuples and two `guest` tuples on one publication, then calls `authority.readRoles publication Viewer` through `checkConformance` from `relay-pagination-conformance`. The expected rows are one walk with page size 100, used as the canonical order, because En's order is internal to it. All six invariants pass at page sizes 1, 7 and 20:
  - Completeness: every expected row appears once and in order.
  - BackwardSymmetry: forward and backward walks agree.
  - BoundaryHonesty: continuation flags never promise a phantom page.
  - CursorDeterminism: replaying a request reproduces the page.
  - EdgeOrderInvariance: both directions return the canonical edge order.
  - PageInfoCursorConsistency: the start and end cursors match the boundary edges.

  No guest subject appears.

Milestone 2 is accepted when the following hold.

- `testConformance` passes over `listShares` in the management suite. The fixture inserts at least 30 non-pending share rows directly in SQL, a group of them with an identical `created_at` spanning a page boundary at page size 7, plus pending rows that must never appear.
- `status=revoked`, `status=expired` and `status=active` each return only matching rows.
- `status=bogus` answers 400 with `{"code": "invalid_filter", "parameter": "status", ...}` under `application/json`.
- No response body contains a `token`, `digest` or `url` key.
- A link revoked through `DELETE .../shares/{share}` shows `status` `revoked` and a non-null `revokedAt`.
- The migration applies cleanly to a database already at the previous migration and populated by the existing share tests. Re-running the migration job is a no-op, because the composed migration plan records it as applied.

Milestone 3 is accepted when the following hold.

- `testConformance` passes over the label listing with at least 25 labels.
- Labelling a withdrawn revision's label hides that label from the listing.
- An erased publication answers 404 `publication_unavailable`.
- `cabal test hanmoto-api:hanmoto-api-openapi` passes with the three new operations in the served-path list, each declaring 400, 401, 403, 404 and 503 and carrying the bearer security requirement.
- `just openapi-check` is clean.
- `just api-validate` accepts the workspace, and the unauthenticated Hurl blocks pass against a locally started server, each asserting 401 with `Content-Type` `application/problem+json`.


## Idempotence and Recovery

All three routes are reads, so calling them repeatedly changes nothing. The migration runs once through the composed migration plan ([ADR 001](../adr/001-compose-one-postgresql-migration-plan.md)). If it fails partway on a development database, it runs in the migration job's transaction, so nothing is half-applied. Fix the SQL and re-run `hanmoto-migrate`. Do not edit an applied migration file on a shared database. Add a new one instead. The backfill `UPDATE`s are safe to repeat. The En acceptance walk writes tuples under fresh random publication IDs on each run, so repeated runs do not interfere. Use only a dedicated En deployment, never a shared tenant. If the migration number collides with another plan's at merge time, rename the file and its `manifest` line before merge. The SQL does not depend on its number.


## Interfaces and Dependencies

New public HTTP operations:

- `GET /v1/publications/{publication}/roles/{role}`, which requires `can_manage`.
- `GET /v1/publications/{publication}/shares`, which requires `can_share_internal` and takes an optional `status` of `active`, `revoked`, `expired` or `any`.
- `GET /v1/publications/{publication}/labels`, which requires `can_view`.

Each takes `first`, `after`, `last` and `before`, with a default page size of 20 and a maximum of 100, and answers 200 `Connection`, 400 `RelayPageError`, and 401, 403, 404 or 503 as problem documents (plus the EP-9 500 arm if `Page.hs` includes it).

New DTO module `Hanmoto.Api.Publication.Access` defines `RoleName`, `SubjectKind`, `RoleAssignment`, `ShareStatus`, `ShareStatusFilter`, `ShareView` and `LabelView`. The new authority function is `Hanmoto.Server.Authority.Authority.readRoles :: PublicationId -> Relation -> PageRequest -> IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))`, implemented by `Hanmoto.Server.En.bindEn`. The new provider helper is `Hanmoto.Server.ProviderHttp.queryProvider`. The new store queries are `Hanmoto.Server.ShareStore.listShares` and `Hanmoto.Publication.Store.readLabelPage`, both built with `Relay.Pagination.Hasql.paginate`. There is one new migration, which adds `created_at` and `revoked_at` to `hanmoto.share_links`.

External dependencies:

- En's `POST /v1/relationships/query` (mori://shinzui/en, `en-servant/src/En/Tuple/Api.hs`). Confirm that the management credential is allowed to call it on the deployed En. If it is not, record friction and stop M1.
- The relay-pagination packages at the version EP-10 pins. EP-10 pins the 0.2 cohort (`^>=0.2.0.0`, mori://shinzui/relay-pagination) and owns that choice.

Prerequisite: [EP-10](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) M1 accepted. [EP-10](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) as a whole is a soft dependency, because this plan follows its conventions for filter errors and conformance fixtures. Consumers: [EP-13](13-administer-every-publication-through-an-inherited-en-policy.md) reuses these routes for administrators unchanged, because En's arrow grants them `can_manage`. [EP-14](14-publish-the-interface-developer-guide-and-prove-user-and-administrator-workflows.md) exercises them in the live journeys.
