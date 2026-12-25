---
id: 36
slug: create-and-govern-collections-through-the-management-api
title: "Create and govern collections through the management API"
kind: exec-plan
created_at: 2026-12-23T21:21:05Z
intention: "intention_01majca33yepssqj61be8tjj9c"
master_plan: "docs/masterplans/7-group-publications-into-collections-that-share-permissions.md"
provenance:
  created_by:
    model: "claude-fable-5-2"
    harness: "claude-code"
    at: 2026-12-23T21:21:05Z
  reviews:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:14:26Z
      verdict: "changes-requested"
      note: "Bind fingerprints to the mutation verb and test create versus rename under one key. Coordinate deletion with pending moves so recovery cannot append activity to a tombstone."
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:39:23Z
      mode: "update"
      note: "Bind operation kind to each fingerprint and guard deletion against unfinished membership changes under the exclusive lock."
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:58:11Z
      mode: "implement"
      note: "Implement collection lifecycle, governance, paged reads, deletion recovery and HTTP checks."
---

# Create and govern collections through the management API

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Hanmoto can already decide what a role on a collection means, because [docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md](35-inherit-publication-roles-from-an-en-collection-relation.md) added the `collection` object to the authorization schema. Nothing can create a collection yet. A collection is a named group of publications whose role holders receive the same role on every publication in it.

After this plan a deployment member can create a collection, find it in a paged list, read it, rename it, grant and revoke its four assignable roles, hand its ownership to another person or team, read who changed what, and delete it. All of it is served under `/v1/collections` by the management API, documented in `docs/openapi.json`, and callable from the typed Haskell client. Every change is journaled before it reaches the authorization service, so a retried request never applies twice and an interrupted one finishes on the next attempt. `GET /v1/session` tells an interface whether to show a "New collection" action through the capability `create_collection`.

Putting publications into a collection is the work of [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md). This plan builds the table that plan fills, and its deletion already releases any members it finds.

To see it working, start a standalone server whose En has the collection schema and send these requests as a member who may create publications. `$COLLECTION` is a fresh identifier of the form `col_` followed by 26 characters.

```bash
curl -sS -X PUT "$HANMOTO_URL/v1/collections/$COLLECTION" \
  -H "Authorization: Bearer $HANMOTO_TOKEN" -H "Idempotency-Key: create-1" \
  -H 'Content-Type: application/json' -d '{"title":"Board reviews"}'
curl -sS "$HANMOTO_URL/v1/collections/$COLLECTION" -H "Authorization: Bearer $HANMOTO_TOKEN"
```

```text
{"collection":"col_…","changed":true}
{"summary":{"collection":"col_…","title":"Board reviews","description":null,"owner":"user_…","createdAt":"…","updatedAt":"…","publicationCount":0},"capabilities":["view","contribute","manage","delete"]}
```


## Progress

- [x] M1 passed on 2026-12-25. The management, pagination and OpenAPI tests covered collection creation, visibility, replay and rename. The migration, the storage modules, the journal and fence, and the routes `createCollection`, `getCollection`, `listCollections` and `renameCollection` pass the in-process management and pagination suites. `GET /v1/session` reports `create_collection`, and the OpenAPI test accepts the four operations.
- [x] M2 passed on 2026-12-25 with the role and activity tests and the tied-time pagination walk. `listCollectionRoles`, `setCollectionRole`, `transferCollectionOwner` and `listCollectionActivity` pass the in-process suite, including a replayed grant that records one activity entry and an administrator's grant recorded as `administrative: true`.
- [x] M3 passed on 2026-12-25. Recovery by receipt, another delete and the worker all passed, along with both pending-link checks and all 12 perimeter requests. `deleteCollection` releases seeded members, leaves a tombstone and resumes after an interrupted En call. `tests/api/collections.hurl` validates in the workspace, the perimeter suite passes against the real binary, and `just openapi-check` shows no difference.


## Surprises & Discoveries

The standalone executable and the management test both import the recovery function, so the server library exposes the handler module.


## Decision Log

On 2026-12-25 the nine routes were compiled together because they share two Servant records and one journal. The management scenarios and pagination checks verify the milestones separately. Completion locks the receipt with SELECT FOR UPDATE and writes the actual result after projecting the change in the same transaction. This allows an unchanged rename to return false. Activity keys use the operation fingerprint so separators in an actor or key cannot cause collisions.

- Decision: An unfinished `create` intent is the reservation of a collection identifier. `hanmoto.collections` has no provisioning status, and the row is inserted by the transaction that finishes the intent.
  Rationale: The MasterPlan fixes the row's status to `active` or `deleted`. [ADR 005](../adr/005-gate-management-on-publication-authority.md) only requires that the intent be recorded in PostgreSQL before the ownership tuples are written, and the journal row does that. A collection therefore becomes readable only after its tuples exist.
  Date: 2026-12-23.

- Decision: Deleting a collection removes its `hanmoto.collection_members` rows in the one transaction that finishes the delete intent, after the En loop has released every member link. It does not delete them batch by batch.
  Rationale: If the server stops between an En batch and its row deletion, the resumed loop no longer sees those links in En and would leave their rows behind. Deleting every row of the collection at the end is correct whatever En returned. It also gives [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md) one place, the delete branch of `finishCollectionIntent`, to add each released publication's activity entry.
  Date: 2026-12-23.

- Decision: Every collection route answers 404 `collection_unavailable` to a caller who lacks `can_view`, and 403 `permission_denied` only to a caller who can view the collection but lacks the route's permission. A repeated delete is answered from the journal before any En check.
  Rationale: The MasterPlan defines `collection_unavailable` as "absent, deleted or not visible to the caller", so a collection's existence is not revealed. Deletion removes every tuple of the collection, so the caller who deleted it can no longer pass an En check. Returning that caller's own recorded result, matched by actor, key and fingerprint, reveals nothing new and keeps the delete retriable.
  Date: 2026-12-23.

- Decision: Deletion also deletes the collection's other journal rows and all of its activity except one `deleted` entry.
  Rationale: `create` and `rename` intents and `renamed` activity hold the title and description, which are erasable descriptive data under [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) and [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md). Publication erasure removes its role intents and activity the same way.
  Date: 2026-12-23.

- Decision: `relation=editable` on `GET /v1/collections` selects the collections the caller may contribute to (`Contribute`). `any`, `owned` and `managed` select by `View`, `Own` and `Manage`.
  Rationale: The listing reuses `PublicationRelationFilter`, whose `editable` value means "I can add content here" for publications. Contributing is the matching act on a collection.
  Date: 2026-12-23.

- Decision: `CollectionActivityEntry` encodes an absent field as `null` and has no `kind` filter. The existing `ActivityEntry` omits absent fields.
  Rationale: The MasterPlan's example shows `"agentSession": null`, and null is what `CollectionSummary.description` and the other generically derived shapes already use. Seven kinds on a short feed do not need a filter, and one can be added later without breaking clients.
  Date: 2026-12-23.

- Decision: Unfinished collection intents are completed by the caller's retry or by the next authorized mutation of that collection. An unfinished delete is also completed by a background pass that runs every 30 seconds, and by any authenticated `DELETE` on that collection, which then answers 404. No other kind of intent is recovered in the background.
  Rationale: The first rule is the one [ADR 005](../adr/005-gate-management-on-publication-authority.md) set for publication role intents. A delete needs more, because once its roles are cleared no one can pass a check to reach the first rule and no listing shows the collection to anyone. Its title would stay in the database, and its member publications would keep naming a collection nobody can open. The background pass ends that state without anyone having to know the identifier. Completing a delete that was already authorized grants nothing and reveals nothing.
  Date: 2026-12-23.


- Decision: Bind each request to its named action and refuse deletion before reservation when any pending membership change names the collection.
  Rationale: Create and rename accept the same body. A replay must distinguish them. Holding the exclusive fence for the pending check prevents a new move racing deletion while leaving the recovery worker free to acquire both ends after a conflict.
  Date: 2026-12-25.


## Outcomes & Retrospective

All nine operations shipped together. The build, management suite, both collection pagination walks, OpenAPI suite, generated document comparison, Hurl validation and perimeter run passed. PostgreSQL retains only the deletion receipt and deletion activity after release. EP-37 adds publication-side activity. No friction entries required triage.


## Context and Orientation

Hanmoto is a Haskell service that stores immutable revisions of HTML publications. Its packages are `hanmoto-api` (HTTP route types and the OpenAPI document), `hanmoto-core` (domain and PostgreSQL store), `hanmoto-server` (handlers and providers), `hanmoto-client` (the typed client and the `hanmoto` CLI) and `hanmoto-migrations`. Run every command from the repository root inside `nix develop`. This plan is the second child of [docs/masterplans/7-group-publications-into-collections-that-share-permissions.md](../masterplans/7-group-publications-into-collections-that-share-permissions.md). Its Integration Points section fixes the names, routes, JSON shapes and table columns used below. The sibling plans are files in `docs/plans/`, and "plan 35", "plan 37", "plan 38" and "plan 39" below mean the files whose names begin with those numbers; each is linked by path where it first matters.

**En, tuples and the Authority port.** En (mori://shinzui/en) is the authorization service. It stores *tuples* of the form `object#relation@subject`, such as `collection:col_1#editor@person:user_7`, and answers whether a subject holds a permission that the schema `config/publication.en` derives from them. Handlers never call En directly. They call the *Authority port*, the record `Authority` in `hanmoto-server/src/Hanmoto/Server/Authority.hs`, whose functions are bound to En by `hanmoto-server/src/Hanmoto/Server/En.hs` and to an in-memory fake by the tests. A *fresh* check is one made for this request with full consistency: `Auth.requirePermission authority True caller permission resource`.

**What plan 35 must have delivered.** This plan needs all of [docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md](35-inherit-publication-roles-from-an-en-collection-relation.md). Confirm before starting:

```bash
grep -c "^object collection" config/publication.en
grep -n "CollectionId" hanmoto-core/src/Hanmoto/Publication/Identity.hs
grep -n "Contribute\|ExistingCollection\|lookupCollections\|changeCollectionRelations\|readCollectionRoles\|holdsDirectlyOn\|releaseCollectionMembers\|clearCollection" hanmoto-server/src/Hanmoto/Server/Authority.hs
grep -n "collectionRoles\|memberships" hanmoto-server/test/ManagementTest.hs
```

The first prints `1`. The second shows `type CollectionId = KindID "col"`. The third shows the permission `Contribute`, the resource `ExistingCollection` and the six port functions. The fourth shows the two references the fake authority keeps: `collectionRoles`, a map from collection to role holders, and `memberships`, a map from publication to collection. If any is missing, plan 35 is not finished and this plan cannot start. On a collection, `View`, `Contribute`, `Manage` and `Erase` are En's `can_view`, `can_contribute`, `can_manage` and `can_erase`, and `Own` is `direct_erase`. An administrator holds the four `can_*` permissions through the tuple `collection:<id>#policy@publication_policy:hanmoto`, which `LinkPolicy` writes. `holdsDirectlyOn` answers whether the caller holds the permission through a role and not through that link.

**The handler shape.** `hanmoto-server/src/Hanmoto/Server/Management.hs` holds the publication handlers and the helpers other handler modules import: `route` and `routePage` authenticate the bearer token and turn a failure into a response, `authorize` runs a check, `provider` maps an authority failure (denied to 403 `permission_denied`, unreachable to 503 `authorization_unavailable`), `db` runs a store action, `failed spec detail` builds a failure from a problem spec, `readPage` and `parseFilter` serve lists, and `subjectText` prints a subject's bare identifier. `hanmoto-server/src/Hanmoto/Administration/Handler.hs` is the model of a handler module that lives outside that file. Three names this plan needs are defined there but not exported: `Operation` (the handler monad, `ExceptT Failure IO`), `actor` (the caller as a `CommandActor`) and `roleAssignment` (a subject as a `RoleAssignment`). The failure `Hidden` renders as `publication_unavailable`, so collection handlers must not use it.

**How publication roles are changed today.** `changeRole`, `configureRole`, `transferOwner` and `createPublication` in that file, with `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs`, are the pattern to copy. A *fence* is a PostgreSQL session advisory lock held on a dedicated connection for the length of a mutation, so two changes to one subject never interleave. `withRoleFence` takes `pg_advisory_lock(hashtextextended('hanmoto:roles:<publication>', 0))` with `lock_timeout` at five seconds. An *intent journal* is a table in which the handler records what it is about to ask En, before asking. The row is *reserved* with a null result and *finished* with the response, and a unique partial index allows one unfinished row per subject. An *idempotency key* is the `Idempotency-Key` request header (1 to 256 characters, parsed by `Hanmoto.Publication.Revision.operationKey`). For collection requests the *fingerprint* is SHA-256 over a stable JSON tuple of collection ID, actor principal, operation key, operation ID and typed request payload (null for delete). Use the route's operation ID even when two routes accept identical bodies. Exclude timestamps and resolved relationships. A repeated request with the same key and fingerprint receives the stored result, and the same key with another fingerprint receives 409 `operation_key_conflict`. The fingerprint is also handed to the port as the key of the write, and En's relationship writes are idempotent, so repeating one is harmless.

**The wire conventions.** Routes are Servant records in `hanmoto-api`. `hanmoto-api/src/Hanmoto/Api/Publication.hs` defines `Credentials` (the `Authorization` and `X-En-Biscuit` headers), `Retriable` (credentials plus `Idempotency-Key`, not yet exported), `Reply` (a JSON success or a problem), and the shapes `RoleRequest`, `TransferOwnership` and `PublicationRelationFilter`. A *problem document* is an RFC 9457 `application/problem+json` body whose `code` comes from `problemCatalog` in `hanmoto-api/src/Hanmoto/Api/Result.hs`. A *Relay page* is the list envelope `{"edges":[{"node":…,"cursor":…}],"pageInfo":{…}}`, requested with `first` and `after` or `last` and `before`, 20 items by default and 100 at most. `hanmoto-api/src/Hanmoto/Api/Page.hs` provides `Paged` and the 400 body `RelayPageError`, with codes such as `invalid_filter`. `hanmoto-core/src/Hanmoto/Publication/Catalog.hs` shows a keyset-paged listing and `hanmoto-core/src/Hanmoto/Publication/Activity.hs` an activity table with its reader.

**The tests.** `hanmoto-server/test/ManagementTest.hs` (`just management-test`) runs one long in-process scenario against a temporary PostgreSQL and the fake authority, as the bearer tokens `owner`, `member`, `administrator` and `agent`. `hanmoto-server/test/PaginationTest.hs` walks every list with the Relay conformance checker. `hanmoto-api/test/OpenApiTest.hs` pins the served paths, the operation ids and the error responses. `tests/api/*.hurl` are HTTP checks registered in `hurl-workbench.dhall`.

**Relevant ADRs.** [ADR 001](../adr/001-compose-one-postgresql-migration-plan.md) puts application tables in the `hanmoto` schema through the files listed in `hanmoto-migrations/migrations/application/manifest`. [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) makes descriptive data such as titles removable. [ADR 005](../adr/005-gate-management-on-publication-authority.md) requires a relationship change to be recorded before En is written, retried under a stable key and serialized by a fence. [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) fixes the problem dialect. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) separates `direct_*` from `can_*` permissions, records an administrator's act as *administrative*, and requires a schema to be live in En before a server that writes its tuples. [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) lists by intersecting En's lookup with a PostgreSQL table under a keyset sort. [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md) reads role holders from En and passes En's cursors through. [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md) writes activity rows in the committing transaction under a source key unique per subject. Plan 35 validates the authorization policy in [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md). This plan verifies deletion and replay against that record. If this plan builds something that record contradicts, amend it in the same change.

**Out of scope.** Membership routes, the `collection` filter and field on publications, and creating a publication inside a collection belong to plan 37. CLI commands belong to [docs/plans/38-manage-collections-and-roles-from-the-hanmoto-cli.md](38-manage-collections-and-roles-from-the-hanmoto-cli.md). Real-provider journeys and `docs/user/` belong to [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md). Collections are not Keiro aggregates and publish no `hanmoto.v1` facts.


## Plan of Work

The work is three milestones. Each adds route fields to the same records, so each ends with a compiling server, a passing in-process suite and a regenerated `docs/openapi.json`. The exact types and signatures named here are listed in Interfaces and Dependencies.

### Milestone 1: a collection exists

At the end a member can create, read, list and rename a collection, and the session reports `create_collection`. Accept it with `just management-test`, `cabal test hanmoto-server:hanmoto-server-pagination` and `cabal test hanmoto-api:hanmoto-api-openapi`.

**The migration.** Add one file to `hanmoto-migrations/migrations/application/` and append its name to `manifest` in that directory. The cabal file already globs `*.sql`. Take the next free number when writing; it is 0020 on 2026-12-23, so check the manifest again before writing. If [EP-34](34-manage-deployment-membership-with-the-hanmoto-cli.md) lands concurrently, preserve its member routes, fixture fields, OpenAPI entries and tests. Regenerate the combined document.

```sql
CREATE TABLE hanmoto.collections (
    collection_id text PRIMARY KEY,
    title text,
    description text,
    status text NOT NULL CONSTRAINT collections_status CHECK (status IN ('active', 'deleted')),
    owner text NOT NULL,
    created_by text NOT NULL,
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    CONSTRAINT collections_tombstone CHECK (
        (status = 'active' AND title IS NOT NULL)
        OR (status = 'deleted' AND title IS NULL AND description IS NULL))
);
CREATE INDEX collections_updated_desc_id_asc
    ON hanmoto.collections (updated_at DESC, collection_id ASC) WHERE status = 'active';

CREATE TABLE hanmoto.collection_members (
    publication_id text PRIMARY KEY REFERENCES hanmoto.publication_state (publication_id),
    collection_id text NOT NULL REFERENCES hanmoto.collections (collection_id),
    added_by text NOT NULL,
    added_at timestamptz NOT NULL
);
CREATE INDEX collection_members_by_collection
    ON hanmoto.collection_members (collection_id, publication_id);

CREATE TABLE hanmoto.collection_intents (
    collection_id text NOT NULL,
    actor text NOT NULL,
    operation_key text NOT NULL,
    fingerprint text NOT NULL,
    intent jsonb NOT NULL,
    result jsonb,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    completed_at timestamptz,
    PRIMARY KEY (collection_id, actor, operation_key),
    CONSTRAINT collection_intents_completion CHECK ((result IS NULL) = (completed_at IS NULL))
);
CREATE UNIQUE INDEX collection_one_pending_intent
    ON hanmoto.collection_intents (collection_id) WHERE result IS NULL;

CREATE TABLE hanmoto.collection_activity (
    activity_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    collection_id text NOT NULL REFERENCES hanmoto.collections (collection_id),
    source_key text NOT NULL,
    recorded_at timestamptz NOT NULL,
    kind text NOT NULL CONSTRAINT collection_activity_kind CHECK (kind IN (
        'created', 'renamed', 'role_changed', 'owner_transferred',
        'publication_added', 'publication_removed', 'deleted')),
    actor text NOT NULL,
    agent_session text,
    administrative boolean NOT NULL DEFAULT false,
    details jsonb NOT NULL DEFAULT '{}'::jsonb,
    UNIQUE (collection_id, source_key)
);
CREATE INDEX collection_activity_feed
    ON hanmoto.collection_activity (collection_id, recorded_at DESC, activity_id ASC);
```

`collection_intents` has no foreign key because a `create` intent is reserved before the collection row exists. `collection_members` references `hanmoto.publication_state` as `hanmoto.publication_policy_links` does in migration 0007; that row outlives erasure, so the reference never blocks one. This plan creates `collection_members` and only ever deletes from it.

**Storage in `hanmoto-core`.** Add `hanmoto-core/src/Hanmoto/Collection/Store.hs` and `hanmoto-core/src/Hanmoto/Collection/Activity.hs` and list both under `exposed-modules` in `hanmoto-core/hanmoto-core.cabal`. `Store` reads and writes `collections` and `collection_members`. Its `listCollections` follows `listCatalog` in `Hanmoto.Publication.Catalog`: a `SortSpec` of `updated_at` descending then `collection_id` ascending, the visible identifiers bound as one `text[]` parameter, `status = 'active'`, an optional title search with `%`, `_` and `\` escaped, and `publicationCount` as a correlated count over `collection_members`. `Activity` mirrors `Hanmoto.Publication.Activity`: a kind enumeration with its text form, `recordCollectionActivity`, which inserts with `ON CONFLICT (collection_id, source_key) DO NOTHING` and, when it inserted, raises the collection's `updated_at` to the entry's time, and a page reader sorted by `recorded_at` descending then `activity_id` ascending.

**The journal and the fence.** Add `hanmoto-server/src/Hanmoto/Server/CollectionJournal.hs`, exposed in `hanmoto-server/hanmoto-server.cabal` beside `Hanmoto.Server.RoleJournal`, and written the same way. `withCollectionFence settings mode collection action` copies `withRoleFence` with the key `hanmoto:collection:<id>`; `ExclusiveFence` calls `pg_advisory_lock` and `SharedFence` calls `pg_advisory_lock_shared`. A `CollectionIntent` carries the actor, the agent session, the operation key, the fingerprint, the `administrative` flag and a `CollectionAction`, which is one of create, rename, role change, transfer and delete with the data each needs. `reserveCollectionIntent` inserts the row, `readCollectionIntent` finds the caller's row by actor and key, `pendingCollectionIntent` finds the unfinished row, and `finishCollectionIntent` is one `Hasql.Transaction` that locks the receipt with `SELECT … FOR UPDATE`, applies the action to the tables, records its activity and stores the `CollectionResult`. If the row was already finished it changes nothing and returns the stored result.

**The API module.** Add `hanmoto-api/src/Hanmoto/Collection/Api.hs`, exposed in `hanmoto-api/hanmoto-api.cabal`. Export `Retriable` from `Hanmoto.Api.Publication`. Define `CollectionDraft`, `CollectionSummary`, `CollectionDetail` and `CollectionResult` as the MasterPlan gives them, deriving `FromJSON`, `ToJSON` and `ToSchema` generically as `PublicationDraft` does, and the two route records, with the fields `list`, `create`, `detail` and `rename` in this milestone. The `relation` parameter reuses `PublicationRelationFilter`, whose parameter schema is already declared in `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`. Mount the routes in `ServiceApi` in `hanmoto-api/src/Hanmoto/Api.hs` as `collections :: mode :- "v1" :> "collections" :> NamedRoutes CollectionsRoutes`. In `hanmoto-api/src/Hanmoto/Api/Result.hs` add, export and append to `problemCatalog`: `collectionId` (`collection_id`, 400, "Invalid request"), `collectionUnavailable` (`collection_unavailable`, 404, "Collection unavailable"), `collectionExists` (`collection_exists`, 409, "Conflict") and `collectionConflict` (`collection_conflict`, 409, "Conflict"), none retryable. Add `collectionClient` to `hanmoto-client/src/Hanmoto/Client.hs` beside `publicationClient`.

**The handler.** Add `hanmoto-server/src/Hanmoto/Collection/Handler.hs` under `other-modules`, exporting `collectionServer`, and set `collections = collectionServer settings` in `serveRoutes` in `hanmoto-server/src/Hanmoto/Server/App.hs`. Export `Operation`, `actor` and `roleAssignment` from `Hanmoto.Server.Management`; nothing else in that file changes. Every mutation goes through one function, in this order:

1. Parse the path identifier with `KindID.parseText @"col"` (400 `collection_id`) and the key with `operationKey` (400 `idempotency_key`).
2. Verify any supplied proof with `Auth.verifyCallerProof`, compute the action-specific fingerprint above, then take the exclusive fence. A lock that cannot be taken is 503 `database_unavailable`.
3. Read the caller's own journal row for this key and collection. A different fingerprint is 409 `operation_key_conflict`. A finished row returns its stored result. An unfinished row is applied and its result returned. Replaying a result needs no new permission check. Resuming the original authorized action may repeat its En write.
4. Decide reachability. For create, require a fresh `Create` on `Auth.DeploymentPolicy`, which En evaluates as `can_create` on `publication_policy:hanmoto`. For every other route the row must be active and the caller must hold `View`, else 404 `collection_unavailable`; then require the route's permission fresh, else 403 `permission_denied`. The `View` check calls `Auth.requirePermission` directly and maps `Left Auth.Denied` to `failed Problems.collectionUnavailable …`, because `authorize` would turn it into a 403.
5. Settle earlier work on the collection. For create, an existing row of either status, or an unfinished intent reserved by another request, is 409 `collection_exists`. For the other routes, apply the unfinished intent if there is one. If it was a delete, answer 409 `collection_conflict`. Otherwise repeat the fresh check, as `changeRole` does, because the finished change may have removed the caller's role.
6. Build the action and compute `administrative` as the negation of `holdsDirectlyOn principal permission (ExistingCollection collection)`. It is false for create.
7. Reserve the intent, then apply it.

Applying an intent performs its En write, if it has one, under the fingerprint as mutation key, then runs `finishCollectionIntent`. Create validates a non-blank title (400 `title`) and chooses the owner as `createPublication` does: a person owns what they create; an agent's accountable owner becomes owner and the agent becomes editor; an unowned agent is 403 `owner_required`; an agent whose owner cannot be read is 503 `authorization_unavailable`. Its En write is `changeCollectionRelations` with those roles and `LinkPolicy` in one batch, and its finishing transaction inserts the row and records `created`. Rename (fresh `Manage`) validates the title, has no En write, updates the row only if the title or description differs, records `renamed` only then, and reports that as `changed`. Activity source keys are `<kind>:<fingerprint>`, so one intent records at most one entry.

`getCollection` reads the active row and requires `View`, answering 404 `collection_unavailable` for a missing row and for a denied caller alike, then asks `checkMany` for `View`, `Contribute`, `Manage` and `Erase` and names the granted ones `view`, `contribute`, `manage` and `delete`. `listCollections` maps `relation` to a permission (`any` to `View`, `owned` to `Own`, `managed` to `Manage`, `editable` to `Contribute`), rejects a `q` containing a NUL character with `invalidFilter`, calls `Auth.verifyCallerProof` and `lookupCollections`, and pages the intersection with `readPage`. An administrator receives every collection because each is policy-linked at creation.

**Session, OpenAPI and tests.** In `hanmoto-server/src/Hanmoto/Session/Handler.hs` add `(Auth.Create, "create_collection")` after the `create_publication` pair. Add the four operation ids to `operationIds` in `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`. In `hanmoto-api/test/OpenApiTest.hs` add `/v1/collections` and `/v1/collections/{collection}` to `servedPaths` in sorted position (after `/v1/associations/resolve`), `listCollections` to `pageOperations`, and a `validate` line for each of the four shapes. In `hanmoto-server/test/ManagementTest.hs` the fake's `check` refuses `Create` on `DeploymentPolicy` while its `checkMany` grants it; make `check` grant it, and change the assertion `session.capabilities @?= ["create_publication"]` to expect `["create_publication", "create_collection"]`. Add a block before the `exerciseCli` call that proves the acceptance behaviors of this milestone. In `hanmoto-server/test/PaginationTest.hs` give the fixture authority a `lookupCollections` that returns 45 seeded collections with tied update times and add a `testConformance` walk of the collection list.

### Milestone 2: roles and audit

At the end a manager can grant and revoke roles, an owner can hand the collection over, and both can read who did what. Accept it with `just management-test`, the pagination suite and the OpenAPI test.

Add the fields `listRoles`, `setRole`, `transfer` and `activity` to `CollectionRoutes`, and the shape `CollectionActivityEntry` with its kind wire type, modelled on `ActivityKindWire` in `hanmoto-api/src/Hanmoto/Api/Publication/Activity.hs`. The entry has `activity`, `kind`, `recordedAt`, `actor`, `agentSession`, `administrative` and the kind's own fields: `title` (created, renamed), `roleChanges` as a list of the existing `RoleChangeView` (role_changed), `owner` (owner_transferred) and `publication` (publication_added and publication_removed, which plan 37 writes).

`setCollectionRole` (fresh `Manage`) takes the existing `RoleRequest`. As in `configureRole`, a grant resolves the principal with `Auth.ActiveOnly` and a removal with `Auth.AnyLifecycle`, so a non-member cannot be granted a role (403 `permission_denied`) and a departed member's role can still be removed. The action is one `PutRelation` or `RemoveRelation` written with `changeCollectionRelations`, and its finishing transaction records `role_changed` with details `{"changes": [RelationChange]}`. `transferCollectionOwner` (fresh `Erase`) takes `TransferOwnership`. If the named owner is the row's owner it writes nothing and returns `changed: false`. Otherwise it resolves the old owner with `AnyLifecycle` and the new one with `ActiveOnly`, refuses an agent with 400 `owner` ("A collection owner must be a person or team") before calling En, writes `[PutRelation new Owner, RemoveRelation old Owner]`, and its finishing transaction sets `collections.owner` and records `owner_transferred` with `{"owner": …}`.

`listCollectionRoles` (`Manage`) parses the lenient `{role}` capture, answers 404 `collection_unavailable` for an unknown role as `listRoles` answers for a publication, and returns `readCollectionRoles` mapped through `roleAssignment`. Cursors are En's. `listCollectionActivity` (`Manage`) pages `readCollectionActivityPage` and decodes each row's `details` as `activityEntry` does. Both make the `View` check first, so an outsider sees 404 and a viewer 403.

Extend `operationIds`, `servedPaths` (`…/activity`, `…/owner`, `…/roles`, `…/roles/{role}`), `pageOperations` (`listCollectionRoles`, `listCollectionActivity`) and the DTO validation. Extend the management test block and add a conformance walk of collection activity over seeded rows.

### Milestone 3: deletion and the HTTP checks

At the end an owner or an administrator can delete a collection, its publications survive with only their own roles, and the surface is checked over real HTTP. Accept it with the three suites, `just api-validate`, the perimeter run and `just openapi-check`.

Before reserving a new delete, after the fresh Erase check and under the exclusive collection fence, call `hasPendingMembership` in `Hanmoto.Server.CollectionJournal`. Check unfinished `hanmoto.publication_role_intents` rows for either `JoinCollection` or `LeaveCollection` in `intent.relations` with `contents` equal to this collection ID. Use the tagged JSON pinned by plan 35. On a match return 409 `collection_conflict` without reserving, releasing links or clearing En. Release the fence immediately. The caller can retry with the same key once plan 37 settles the publication. Never take publication locks or call membership recovery inside this exclusive fence. Plan 37 requires shared fences and checks pending deletion on both ends before reserving a change.

Add the `delete` field. `deleteCollection` (fresh `Erase`) reserves a `delete` intent and applies it in three steps. First it calls `releaseCollectionMembers` until it returns an empty list; each call removes up to 100 `publication:<id>#collection@collection:<id>` tuples from En, which is the moment those publications lose the collection's roles. Second it calls `clearCollection`, which removes the collection's role and policy tuples. Third, `finishCollectionIntent` in one transaction deletes every `collection_members` row of the collection, sets the row to `deleted` with a null title and description, deletes the collection's activity and its other journal rows, records one `deleted` entry whose details are `{"released": <count>}`, and stores the result on the delete intent, which is kept. For released publications this plan writes nothing else. Plan 37 extends that transaction to add a `collection_changed` entry to each released publication's activity, using the identifiers `releaseMembers` returns.

Every step can be repeated, so an interrupted delete resumes at step 3 of the mutation order when its caller retries with the same key. After `clearCollection` no one passes an En check on the collection, which is why that step must not ask for one. Until the delete finishes the row stays `active`, and other callers see 404 once the roles are gone. So that a delete whose caller never retries can still be completed, `deleteCollection` has one extra rule between steps 3 and 4: if the collection's unfinished intent is a delete reserved by another request, apply it and answer 404 `collection_unavailable`. The delete was authorized when it was reserved, and the answer is the one a deleted collection gives anyone.

A delete nobody retries must still finish, because its member publications would otherwise keep naming a collection no one can open. Add `recoverCollectionDeletes :: Management -> IO ()` to `Hanmoto.Collection.Handler`. It reads the unfinished intents whose action is a delete and whose `created_at` is more than one minute old, and applies each under the collection's exclusive fence, reporting a failure on standard error without stopping, as `reconcilePolicyLinks` in `hanmoto-server/src/Hanmoto/Server/PolicyLinks.hs` does. In `hanmoto-server/app/Standalone.hs` define `recoverCollections` beside `recoverAnalytics` as a loop that calls it every 30 seconds, and add one `withAsync recoverCollections` to the chain that starts `reconcile`, `mirrorTeams`, `pruneFacts` and `recoverAnalytics`. Plan 37 adds its own loop for membership intents beside this one. Re-read the pending row under the fence and apply only the matching, still unfinished delete. Concurrent passes must not replay stale work.

In the management test, create a collection and two publications as `owner`, write both publications into the fake's `memberships` and into `collection_members` with SQL, give `member` the collection role `Viewer`, and prove the acceptance behaviors below. One delete must be interrupted. The fake has no way to fail `clearCollection`, so add a reference `failClear` beside `failProvision`: while it is set, `clearCollection` removes the entry and then answers `Left Auth.AuthorityUnavailable`, as `changeRelations` does under `failProvision`. That is the hardest case, because the roles are gone and the retry must still finish.

Add `tests/api/collections.hurl`, written like `tests/api/publications.hurl`: create, read, replay the create and compare bodies, rename, list with `first=1`, read the session capability, grant a role to a principal that is not a deployment member and expect 403 `permission_denied`, read the `owner` role page, read activity, delete, replay the delete, and read again expecting 404 `collection_unavailable`. Register it in `hurl-workbench.dhall` with a `collection_id` parameter, a `collections` fragment, a `collections` workflow (`base_url`, `person_token`, `collection_id`) and a recipe with `Schema.Safety.Mutating`. Add two requests to `tests/api/perimeter.hurl`: `GET /v1/collections` without credentials answers 401 `invalid_credentials`, and `GET /v1/collections?first=500` answers 400 `page_size_too_large`. Describe the new recipe in `tests/api/README.md`. Run `just openapi`, then `just format`.


## Concrete Steps

Run everything from the repository root inside `nix develop`. Before the first edit, run the four prerequisite checks in Context and Orientation and find the migration number to take.

```bash
tail -1 hanmoto-migrations/migrations/application/manifest
```

```text
0019-full-resolution-thumbnails.sql
```

If the last line names a later file, use the number after it. After each milestone's edits, build and run the three suites. The management suite must run without `HANMOTO_TEST_EN_URL` set, which selects its in-process mode.

```bash
just build
just management-test
cabal test hanmoto-server:hanmoto-server-pagination
cabal test hanmoto-api:hanmoto-api-openapi
```

Each test command ends with cabal's summary line, and the management suite names its one scenario (timings omitted here).

```text
management authorizes, publishes, and returns authority-filtered history: OK
All 1 tests passed
1 of 1 test suites (1 of 1 test cases) passed.
```

Regenerate the OpenAPI document at the end of each milestone and count the collection operations it holds: four after Milestone 1, eight after Milestone 2, nine after Milestone 3.

```bash
just openapi
grep -o '"operationId": *"[A-Za-z]*Collection[A-Za-z]*"' docs/openapi.json | sort -u | wc -l
just openapi-check
```

```text
9
```

`just openapi-check` prints no diff and exits 0. In Milestone 3, validate the Hurl workspace, then run the perimeter suite against the real binary. The server recipe occupies its terminal; run the suite from a second one and stop the server with Ctrl-C in the first.

```bash
just api-validate
just api-perimeter-server 18080
just api-perimeter 18080
just format
```

`just api-validate` and `just api-perimeter` exit 0. The mutating recipe needs a disposable standalone stack with real Shomei and En that has loaded `config/publication.en`, as `tests/api/README.md` describes for `publications`. With `HANMOTO_TEST_PERSON_TOKEN` exported for a person who holds `creator` on `publication_policy:hanmoto`, run:

```bash
hurl-workbench --workspace hurl-workbench.dhall test recipe collections \
  --allow-mutating --variable base_url=http://127.0.0.1:8080 \
  --variable collection_id=<fresh-collection-id>
```


## Validation and Acceptance

Required acceptance is the in-process block in `hanmoto-server/test/ManagementTest.hs`, the two conformance walks, the OpenAPI test, a clean `just openapi-check`, a valid Hurl workspace and a passing perimeter run. The behaviors below are what the block must assert. The bearer tokens are the fixture's: `owner` and `member` are people, `administrator` administers the deployment, `agent` is an agent owned by `owner`, and `orphan` is an agent with no owner.

**Milestone 1.** As `owner`, `PUT /v1/collections/{c}` with `{"title":"Board reviews"}` and key `k1` answers 200 `{"collection":"<c>","changed":true}`. The same request again returns the same body. A PATCH rename with the original draft and key `k1` returns 409 `operation_key_conflict` with no activity or mutation. Key `k1` with another title is 409 `operation_key_conflict`, and another key on the same identifier is 409 `collection_exists`. A blank title is 400 `title`, the identifier `col_x` is 400 `collection_id`, and a missing key is 400 `idempotency_key`. As `agent`, a create records `owner` as the collection's owner and the agent as `Editor` in the fake's `collectionRoles`; as `orphan` it is 403 `owner_required`. With `failProvision` set, a create is 503 `authorization_unavailable` and the detail is 404 `collection_unavailable`; with it cleared, the same key answers 200 and the detail appears. The detail read by `owner` has `publicationCount` 0 and capabilities `["view","contribute","manage","delete"]`; `administrator` receives the same four; `member`, who has no role, receives 404 `collection_unavailable`. The list as `owner` contains the collection and as `member` does not. As `administrator` it appears under `relation=any` and not under `relation=owned`. `q=board` finds it, and `relation=bogus` is a 400 whose `code` is `invalid_filter`. A rename by `owner` returns `changed: true` and the detail shows the new title; the same rename under a new key returns `changed: false`. After `member` is written into `collectionRoles` as `Viewer`, their rename is 403 `permission_denied`. `GET /v1/session` lists `["create_publication","create_collection"]`. The conformance walk passes over 45 collections with tied update times.

**Milestone 2.** `owner` grants `member` the role `Editor`: the result is `changed: true`, the member's detail lists `["view","contribute"]`, and `GET …/roles/editor` as `owner` returns one edge with `subject` `member` and `subjectKind` `person`. The same listing is 403 `permission_denied` for `member` and 404 `collection_unavailable` for a caller with no role. `GET …/roles/bogus` is 404 `collection_unavailable`. A grant to the unknown principal `stranger` is 403 `permission_denied`. Replaying the grant with its key returns the same body, and the activity holds exactly one `role_changed` entry whose `roleChanges` is `[{"principal":"member","role":"editor","present":true}]`. A grant made by `administrator` is recorded with `administrative: true`, and the owner's with `false`. A transfer to `operator`, the agent, is 400 `owner`. A transfer to the current owner returns `changed: false` and adds no entry. A transfer to `member` returns `changed: true`, the summary's `owner` becomes `member`, and `owner` now receives 404 on the detail. The activity read by `member` lists `owner_transferred` first and `created` last. The conformance walk passes over seeded activity rows.

**Milestone 3.** A collection has two member publications seeded in the fake and in `collection_members`, and `member` is its `Viewer`. `member` reads both publications' details. A delete by `member` is 403 `permission_denied`. With `failClear` set, a delete by `owner` under key `d1` is 503 `authorization_unavailable`; the fake's `memberships` no longer names the collection, and the row is still `active`. With it cleared, the same key answers 200 `{"collection":"<c>","changed":true}`, and so does a third send. A second collection interrupted the same way is finished by a `DELETE` from `administrator` under another key, which answers 404 `collection_unavailable`; its owner's original key then answers 200. A third collection interrupted the same way, whose intent's `created_at` is set two minutes back with SQL, is finished by one call of `recoverCollectionDeletes` with no request at all. Afterwards the detail is 404 `collection_unavailable` for `owner` and `administrator`, the list omits the collection, and a create on the same identifier is 409 `collection_exists`. Read with SQL: the `collections` row has status `deleted` and a null title, `collection_members` holds no row for it, `collection_activity` holds one row of kind `deleted`, and `collection_intents` holds one row. Both publications still answer 200 to `owner`, and `member` now receives 403 `permission_denied` on them.

Seed separate unfinished join and leave intents using the EP-35 JSON encoding. For each, verify a delete of the referenced collection returns 409 `collection_conflict` with unchanged En links, no delete intent and unchanged activity. A pending unrelated role must not block deletion. Mark the test intent complete, retry the identical delete and verify success. Plan 37 exercises a real interrupted move.

**An En without the collection schema.** A server from this plan may meet an En that has not loaded plan 35's schema. Plan 35 verifies that single checks, permission lookup and writes requiring the new schema answer `AuthorityUnavailable`. Relationship filters alone cannot detect a missing schema. Through the handlers that means `GET /v1/collections` and `createCollection` answer 503 `authorization_unavailable` with `retryable: true`. Every other collection route answers 404 `collection_unavailable`, because no collection row can exist yet. Publication routes are unaffected, and the session still reports `create_collection` because that is a permission on the policy object. A create attempted in that state leaves an unfinished intent and no row, and the same key finishes it once the schema is loaded. The Milestone 1 interruption test is this plan's proof of that path. Observing it against a real En belongs to plan 39.


## Idempotence and Recovery

Every build, test and generation command above can be repeated. The suites create and discard their own PostgreSQL databases, and `just openapi` rewrites `docs/openapi.json` from the route types.

The migration is additive and ships no rollback, like the others in the manifest. If another change takes its number before this one merges, rename the file and its manifest line; never renumber a migration that a shared database has applied. The four tables are referenced by nothing older, so a development database that applied a draft of the file can be recreated.

At run time every mutation is safe to resend with its `Idempotency-Key`. A request cut off after its intent was reserved leaves one unfinished row, which blocks nothing but other mutations of that collection until it is finished. It is finished by the same request sent again or by the next authorized mutation of that collection. An interrupted delete may have cleared the roles already, so no one is authorized any longer; it is finished by its own retry, by the background pass within about a minute and a half, or by a `DELETE /v1/collections/<id>` from any authenticated caller under any key, which answers 404 once the deletion is complete. An interrupted create leaves at most an owner tuple and a policy link in En for a collection that has no row; they grant nothing until the create is retried. To see what is unfinished:

```sql
SELECT collection_id, actor, operation_key, intent, created_at
FROM hanmoto.collection_intents WHERE result IS NULL ORDER BY created_at;
```

Deploy in the order [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) requires: load the schema into En, then start the server. A server started first answers 503 to collection listing and creation and loses nothing. The Hurl recipe needs a fresh `collection_id` on each run and deletes what it creates; if a run stops early, send the `DELETE` by hand.


## Interfaces and Dependencies

**Prerequisite.** All three milestones of [docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md](35-inherit-publication-roles-from-an-en-collection-relation.md) must be accepted first: the schema, `CollectionId`, the `Contribute` permission, the `ExistingCollection` resource, the six port functions and the fake authority's `collectionRoles` and `memberships`. The four commands in Context and Orientation confirm them. No library is added. The work uses `hasql`, `hasql-transaction`, `hasql-dynamic-statements`, `relay-pagination-hasql`, `mmzk-typeid`, `servant` and `openapi-hs`, which the packages already depend on. The external service is En, mori://shinzui/en, reached only through the Authority port.

**What this plan defines.** These names are the contract for the sibling plans. Change one only by changing the MasterPlan's Integration Points first.

```haskell
-- hanmoto-core/src/Hanmoto/Collection/Store.hs
data CollectionRow = CollectionRow
  { collection :: !Text, title :: !Text, description :: !(Maybe Text), owner :: !Text,
    createdAt :: !UTCTime, updatedAt :: !UTCTime, publicationCount :: !Int64 }
data CollectionFilter = CollectionFilter { visible :: !(Set CollectionId), search :: !(Maybe Text) }
data CollectionState = CollectionActive | CollectionTombstone
listCollections :: (Store :> es) => CollectionFilter -> PageRequest -> Either CursorError (Eff es (Connection CollectionRow))
readCollection :: (Store :> es) => CollectionId -> Eff es (Maybe CollectionRow)  -- active rows only
collectionState :: (Store :> es) => CollectionId -> Eff es (Maybe CollectionState)
insertCollection :: CollectionId -> Text -> Maybe Text -> Text -> Text -> UTCTime -> Tx.Transaction ()  -- title, description, owner, creator
renameCollectionRow :: CollectionId -> Text -> Maybe Text -> Tx.Transaction Bool
setCollectionOwner :: CollectionId -> Text -> Tx.Transaction ()
entombCollection :: CollectionId -> Tx.Transaction ()
readMembership :: PublicationId -> Tx.Transaction (Maybe CollectionId)
putMembership :: PublicationId -> CollectionId -> Text -> UTCTime -> Tx.Transaction Bool  -- upsert; True if the row changed
deleteMembership :: PublicationId -> Tx.Transaction (Maybe CollectionId)  -- the collection it left
releaseMembers :: CollectionId -> Tx.Transaction [PublicationId]  -- delete all, return them

-- hanmoto-core/src/Hanmoto/Collection/Activity.hs
data CollectionActivityKind
  = CollectionCreated | CollectionRenamed | CollectionRoleChanged | CollectionOwnerTransferred
  | CollectionPublicationAdded | CollectionPublicationRemoved | CollectionDeleted
collectionKindText :: CollectionActivityKind -> Text
data CollectionActivityRecord = CollectionActivityRecord
  { collection :: !CollectionId, sourceKey :: !Text, recordedAt :: !UTCTime, kind :: !CollectionActivityKind,
    actor :: !Text, agentSession :: !(Maybe Text), administrative :: !Bool, details :: !Value }
data CollectionActivityRow = CollectionActivityRow { activityId :: !Int64, entry :: !CollectionActivityRecord }
recordCollectionActivity :: CollectionActivityRecord -> Tx.Transaction Bool  -- also moves updated_at
readCollectionActivityPage :: (Store :> es) => CollectionId -> PageRequest -> Either CursorError (Eff es (Connection CollectionActivityRow))
eraseCollectionActivity :: CollectionId -> Tx.Transaction ()

-- hanmoto-server/src/Hanmoto/Server/CollectionJournal.hs
data FenceMode = ExclusiveFence | SharedFence
withCollectionFence :: Settings.Settings -> FenceMode -> CollectionId -> IO a -> IO (Either () a)
data CollectionAction
  = CreateCollection !Text !(Maybe Text) !Text ![RelationChange]  -- title, description, owner, roles
  | RenameCollection !Text !(Maybe Text)
  | ChangeCollectionRoles ![RelationChange]
  | TransferCollection !(Maybe Text) ![RelationChange]  -- new owner; Nothing when unchanged
  | DeleteCollection
data CollectionIntent = CollectionIntent
  { actor :: !Text, session :: !(Maybe Text), operation :: !Text, fingerprint :: !Text,
    administrative :: !Bool, action :: !CollectionAction }
reserveCollectionIntent :: (Store :> es) => CollectionId -> CollectionIntent -> Eff es ()
readCollectionIntent :: (Store :> es) => CollectionId -> Text -> Text -> Eff es (Maybe (CollectionIntent, Maybe CollectionResult))
hasPendingMembership :: (Store :> es) => CollectionId -> Eff es Bool
pendingCollectionIntent :: (Store :> es) => CollectionId -> Eff es (Maybe CollectionIntent)
finishCollectionIntent :: CollectionId -> CollectionIntent -> UTCTime -> Tx.Transaction CollectionResult

-- hanmoto-api/src/Hanmoto/Collection/Api.hs
data CollectionsRoutes mode = CollectionsRoutes
  { list :: mode :- Credentials (RelayPage 20 100 :> QueryParam' '[Optional, Lenient] "relation" PublicationRelationFilter :> QueryParam' '[Optional, Lenient] "q" Text :> Paged 'GET "Collections visible to the caller" CollectionSummary),
    collection :: mode :- Capture "collection" Text :> NamedRoutes CollectionRoutes }
data CollectionRoutes mode = CollectionRoutes
  { create :: mode :- Retriable (ReqBody '[JSON] CollectionDraft :> Reply 'PUT "Collection created" CollectionResult),
    detail :: mode :- Credentials (Reply 'GET "Collection details" CollectionDetail),
    rename :: mode :- Retriable (ReqBody '[JSON] CollectionDraft :> Reply 'PATCH "Collection renamed" CollectionResult),
    delete :: mode :- Retriable (Reply 'DELETE "Collection deleted" CollectionResult),
    listRoles :: mode :- "roles" :> Capture' '[Lenient] "role" RoleName :> Credentials (RelayPage 20 100 :> Paged 'GET "Holders of a collection role" RoleAssignment),
    setRole :: mode :- "roles" :> Retriable (ReqBody '[JSON] RoleRequest :> Reply 'PUT "Collection role set" CollectionResult),
    transfer :: mode :- "owner" :> Retriable (ReqBody '[JSON] TransferOwnership :> Reply 'PUT "Collection owner transferred" CollectionResult),
    activity :: mode :- "activity" :> Credentials (RelayPage 20 100 :> Paged 'GET "Collection activity, newest first" CollectionActivityEntry) }

-- hanmoto-client/src/Hanmoto/Client.hs
collectionClient :: Text -> CollectionRoutes (AsClientT ClientM)  -- serviceClient.collections.collection
-- hanmoto-server/src/Hanmoto/Collection/Handler.hs
collectionServer :: Maybe Management -> CollectionsRoutes (AsServerT Handler)
```

**For plan 37.** Call the four membership functions and `recordCollectionActivity` inside the transaction that finishes a membership intent. Record `publication_added` and `publication_removed` with details `{"publication": "pub_…"}`, which `CollectionActivityEntry.publication` reads, under a source key unique within the collection. Take `withCollectionFence … SharedFence` on each affected collection, in ascending identifier order, before the publication's role fence. Under those fences require `readCollection` to find the target and reject `DeleteCollection` on either end before reserving new work. Answer `collection_unavailable` for an absent target and `collection_conflict` for a pending delete. Extend the delete branch of `finishCollectionIntent` to record `collection_changed` for each publication `releaseMembers` returns. Plan 37 may add readers to `Hanmoto.Collection.Store`, such as a title lookup for `CollectionRef`, without changing the functions above.

**For plan 38.** The CLI calls `serviceClient.collections.list` and `collectionClient`. Arguments come in route order: `Authorization`, `X-En-Biscuit`, then `Idempotency-Key` on mutations, then the page, filters or body. `listRoles` takes the role before the credentials. Role and transfer requests are the existing `RoleRequest` and `TransferOwnership`, and every mutation returns `CollectionResult`. The codes a command must explain are `collection_id`, `collection_unavailable`, `collection_exists`, `collection_conflict`, `permission_denied`, `owner_required`, `owner`, `title` and `operation_key_conflict`.

Revision 2026-12-25 — Distinguished mutation kinds in replay checks and added a deletion precondition for both ends of unfinished membership changes.
