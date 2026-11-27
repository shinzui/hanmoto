---
id: 12
slug: record-and-serve-publication-activity
title: "Record and serve publication activity"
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
      at: 2026-11-27T14:42:20Z
      mode: "implement"
      note: "Implement and validate the transactional activity projection and feed"
---

# Record and serve publication activity

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A person who manages a publication needs to answer "what happened here, and who did it?" from a UI. Today Hanmoto records that history only in places a UI cannot read: the publication's event stream, the token-free share facts, and the role journal. After this plan, the API serves one newest-first, Relay-paginated activity feed per publication at `GET /v1/publications/{publication}/activity`. It covers creation, retitling, publishing, moving current, labelling, withdrawal, archive and restore, ownership transfer, role changes, share creation and revocation, and erasure, and each entry names the actor, the agent session if any, and the affected revision.

Every entry is written in the same PostgreSQL transaction as the fact it describes. The feed therefore never shows an action that did not commit and never misses one that did. Erasing a publication deletes its descriptive activity and leaves only the erasure entry.

To see it working, start the local stack, publish two revisions, label one, create and revoke a share link, then run `just api-test` with a manager's token. The activity Hurl fragment walks the feed and finds those entries in reverse order. Erase the publication and the feed shows only the erasure to an authorized caller.


## Progress

- [x] 2026-11-27, M1. PostgreSQL tests verified event, share and role activity, receipt replay, backfill and erasure. The live backfill executable inserted five recovered entries, returned zero on the next run and kept only erasure activity for the erased publication.
- [x] 2026-11-27, M2. The typed activity feed passed the management and OpenAPI suites, Relay conformance with duplicate timestamps, and the four-request activity Hurl recipe against the real standalone stack.


## Surprises & Discoveries

Cabal reused the original backfill binary after the threaded RTS option changed. A relink and direct RTS check verified the executable before the live run. See [FRIC-16](../friction-log/16-cabal-kept-the-old-backfill-runtime-after-a-linker-flag-change.md).


## Decision Log

- Decision: Store activity in a new table, `hanmoto.publication_activity`, written in the transaction of each source fact. Do not derive the feed at read time from the event stream, `hanmoto.share_facts` and `hanmoto.publication_role_intents`.
  Rationale: A Relay keyset query needs one indexed table with a total order (see Context and Orientation). Merging three sources at read time cannot use one `SortSpec`. Writing in the same transaction follows [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md), so a row exists exactly when its fact committed.
  Date: 2026-11-27.

- Decision: Give every activity row a `source_key` that is unique within its publication: `event:<stream version>`, `share:<share_facts.sequence>` or `role:<actor>:<operation key>`. Insert with `ON CONFLICT DO NOTHING`.
  Rationale: The live path and the backfill can then write the same fact without duplicating it, in either order, and re-running the backfill is a no-op.
  Date: 2026-11-27.

- Decision: On erasure, delete every activity row for the publication and then insert one `erased` row that holds only the actor and time.
  Rationale: The specification's erased state (docs/initial-spec.md §3) keeps a tombstone with identity and the erasure fact and deletes descriptive metadata. ADR 003 lists the descriptive rows that erasure removes, and activity details (titles, label names, withdrawal reasons, role subjects, share notes) are descriptive. The erased row is the activity form of the tombstone. An administrator audit (MasterPlan EP-13) still needs to see that the publication was erased and by whom.
  Date: 2026-11-27.

- Decision: Backfill with a one-shot executable, `hanmoto-backfill-activity`, in the `hanmoto-server` package. Do not use a SQL migration.
  Rationale: Historical events are stored in Kiroku's tables in the generated codec's JSON shape. Decoding them in SQL would duplicate `Hanmoto.Publication.Generated.Codec` and break silently when the codec changes. The executable reuses the codec and stream lock that `rebuildPublicationProjection` already uses. It runs after `hanmoto-migrate up`, like any other deployment job. The feed works before backfill. It simply shows no history from before the deployment until the job runs.
  Date: 2026-11-27.

- Decision: Reading the feed requires the `Manage` permission (`can_manage`: owners and managers, and administrators once MasterPlan EP-13 lands). The feed is not available to editors or viewers.
  Rationale: The feed reveals role changes, share links and withdrawal reasons, which are management information. Editors already have revision history through `GET .../revisions`.
  Date: 2026-11-27.


## Outcomes & Retrospective

The feed now combines publication events, share facts and completed role changes. Erasure removes prior activity and leaves an erasure entry. [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md) records the projection and backfill boundaries. FRIC-16 was accepted as an incremental Cabal limitation, with a verified relink as the workaround.


## Context and Orientation

Hanmoto is a Haskell service. It stores versioned HTML publications and lets authorized people publish, roll back, label, share and erase them. The repository is split into six Cabal packages. This plan touches four of them. `hanmoto-core` holds the domain and the PostgreSQL store. `hanmoto-api` holds the Servant route types and the wire DTOs ("data transfer objects": the JSON shapes clients send and receive). `hanmoto-server` holds the HTTP handlers and the share and role stores. `hanmoto-migrations` holds numbered SQL files. `hanmoto-server` depends on `hanmoto-core` (see `hanmoto-server/hanmoto-server.cabal`, library `build-depends`), but `hanmoto-core` does not depend on `hanmoto-server`. Code that both the store and the server stores must call therefore goes in `hanmoto-core`.

A publication is backed by one Keiro event stream. Keiro is the event-sourcing framework; Kiroku is its PostgreSQL event store. The events are defined in the generated module `hanmoto-core/src/Hanmoto/Publication/Generated/Domain.hs` as `PublicationEvent`. Its constructors are `PublicationCreated`, `PublicationRetitled`, `PublicationOwnershipTransferred`, `RevisionPublished`, `CurrentRevisionChanged`, `RevisionLabelled`, `RevisionWithdrawn`, `PublicationArchived`, `PublicationRestored` and `PublicationErased`. Every payload carries an `actor :: Text` and a `timestamp :: UTCTime`. `RevisionPublishedData` additionally carries `revisionId`, `sequence`, `setCurrent` and `agentSession`. `CurrentRevisionChangedData`, `RevisionLabelledData` (with `labelId`) and `RevisionWithdrawnData` (with `replacement`) carry `revisionId`. `PublicationOwnershipTransferredData` carries the new `owner`. Do not edit generated modules. They come from `just keiro-scaffold`.

Commands commit in `hanmoto-core/src/Hanmoto/Publication/Store.hs`, function `submitPublicationWith`. It decides the command against a versioned projection, then calls Keiro's controlled append with a `persist` callback. Inside that callback the single new event is in scope as `event`, its stream version as `committedVersion`, the new projection as `projection`, and the original `mutation`. The callback runs `writeProjection`, `writePrivateData`, `advanceReferences`, the caller's `onCommit` hook and `writeReceipt`, all in one transaction. `writePrivateData` maintains the erasable rows: publication metadata, revision messages, label names and withdrawal reasons. Its `ErasePublication` branch deletes those rows, the receipts, the provisioning row and the role intents, and revokes and blanks share links. A command that changes nothing (the "no change" branch) writes a receipt but appends no event, so it must not create activity. A replayed receipt runs nothing.

`rebuildPublicationProjection` in the same file is the model for the backfill. It locks the stream with `lockStreamHistoryForReplayTx`, reads the history in pages with `readStreamForwardTx`, decodes it with `decodeRecorded publicationCodec`, and rewrites projection rows. It never reconstructs private metadata from historical events, because private metadata has its own lifetime.

Share links live in `hanmoto-server/src/Hanmoto/Server/ShareStore.hs`. `activateShare` and `revokeShare` each run one SQL statement whose common table expression changes `hanmoto.share_links` and inserts a token-free row into `hanmoto.share_facts`. That table is defined in `hanmoto-migrations/migrations/application/0006-guest-shares.sql` with an identity column `sequence`, a `kind` of `created` or `revoked`, `actor`, `recorded_at`, `revision_id`, `audience` and `expires_at`. Erasure does not delete share facts. It revokes links directly without writing a fact. See [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md).

Role changes live in `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs` and in `changeRole` and `applyRole` in `hanmoto-server/src/Hanmoto/Server/Management.hs`. A role change is reserved in `hanmoto.publication_role_intents` (defined in `0004-publication-provisioning.sql`, with `created_at`). It is applied to En, the external authorization service, and then finished by `finishRoleIntent`, which writes the result. An ownership transfer is also a role intent, but its `owner` field is set, and it finishes inside `submitPublicationWith`'s hook in the same transaction as the `PublicationOwnershipTransferred` event. The event already describes a transfer, so the role path must create activity only for intents whose `owner` is `Nothing` and whose `relations` list is non-empty. Creation writes its owner and editor tuples directly without the journal, and the `PublicationCreated` event describes it.

Application migrations are numbered SQL files in `hanmoto-migrations/migrations/application/`. The `manifest` file in that directory lists them in order, and the last one at the time of writing is `0006-guest-shares.sql`. Tables live in the `hanmoto` schema and join the single composed migration plan applied by `hanmoto-migrate` ([ADR 001](../adr/001-compose-one-postgresql-migration-plan.md)). Other plans under the same MasterPlan also add migrations, so take the next free number when you write the file.

The HTTP contract follows the haskell-jitsurei API standards. mori://shinzui/haskell-jitsurei/docs/api-servant-routes requires that routes be fields of a `NamedRoutes` record and every operation be a `MultiVerb` with a hand-written `AsUnion`. mori://shinzui/haskell-jitsurei/docs/api-relay-pagination requires every unbounded list to use `RelayPage`, return `Connection` on 200 and `RelayPageError` on 400, run a `SortSpec` keyset query, and ship a conformance test. A keyset query pages by comparing the last row's sort values ("the next rows after `(recorded_at, activity_id)` = X") instead of an offset. mori://shinzui/haskell-jitsurei/docs/api-openapi-from-types requires the OpenAPI document to be derived from the types. The management routes are in `hanmoto-api/src/Hanmoto/Api/Publication.hs` (record `PublicationRoutes`, mounted under `v1/publications/{publication}`), and their handlers are in `publicationServer` in `Management.hs`.

This plan depends on two artifacts that MasterPlan sibling plans introduce. Read them in the working tree before starting M2. The first is the shared error contract in `hanmoto-api/src/Hanmoto/Api/Result.hs`, which [docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md](9-conform-the-management-api-to-the-fleet-http-standards.md) M1 completes with an `InternalFault` arm and a problem catalog. The second is the Relay plumbing that [docs/plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) M1 adds. That covers the `relay-pagination`, `relay-pagination-servant`, `relay-pagination-hasql` and `relay-pagination-conformance` 0.2.0.0 dependencies, the module `hanmoto-api/src/Hanmoto/Api/Page.hs` with its `PageResponses` alias and paginated result union, the `Relay.Pagination.Servant.OpenApi` import in `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`, and a `testConformance` example for the publication listing. Reuse them unchanged. If one of them is not yet in the tree, M2 cannot start.

Relevant ADRs are [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) (commit projections and erasable rows with the event, and erase descriptive rows), [ADR 005](../adr/005-gate-management-on-publication-authority.md) (En decides permissions, and the check happens before reading metadata) and [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) (share facts commit with share state changes). No ADR covers an activity feed yet. This plan creates one at completion.


## Plan of Work

### Milestone 1: project activity with the facts it describes

At the end of this milestone, every committed fact writes one activity row, erasure keeps only the erasure row, and an executable fills in history for existing publications. Nothing is served over HTTP yet. Proof comes from PostgreSQL-backed tests.

Add a migration, `hanmoto-migrations/migrations/application/<NNNN>-publication-activity.sql` (where `NNNN` is the next free number), and append it to `manifest`. It creates the following table and index.

```sql
CREATE TABLE hanmoto.publication_activity (
    activity_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    publication_id text NOT NULL,
    source_key text NOT NULL,
    recorded_at timestamptz NOT NULL,
    kind text NOT NULL CHECK (kind IN (
        'created', 'retitled', 'revision_published', 'current_moved', 'label_set',
        'revision_withdrawn', 'archived', 'restored', 'owner_transferred',
        'role_changed', 'share_created', 'share_revoked', 'erased')),
    actor text NOT NULL,
    agent_session text,
    revision_id text,
    revision_sequence bigint,
    details jsonb NOT NULL DEFAULT '{}'::jsonb,
    UNIQUE (publication_id, source_key)
);

CREATE INDEX publication_activity_feed
    ON hanmoto.publication_activity (publication_id, recorded_at DESC, activity_id ASC);
```

`activity_id` is the unique tie-breaker the Relay sort needs. It is never reused, but its order means nothing beyond breaking ties. `details` holds the descriptive, erasable fields for each kind. Do not add an `administrative` column. [docs/plans/13-administer-every-publication-through-an-inherited-en-policy.md](13-administer-every-publication-through-an-inherited-en-policy.md) M3 owns that column and the `view_granted` kind and will widen the `CHECK` constraint in its own migration.

Create `hanmoto-core/src/Hanmoto/Publication/Activity.hs` and add it to `exposed-modules` of the `hanmoto-core` library. Define a closed sum `ActivityKind` with one constructor per kind above. Give it a `kindText` function and a parser, and give it JSON instances that use the same snake_case strings as the SQL `CHECK`. Define a record `ActivityRecord` with fields `publication`, `sourceKey`, `recordedAt`, `kind`, `actor`, `agentSession`, `revisionId`, `revisionSequence` and `details :: Value`. Export these functions.

```haskell
-- Insert one row inside the caller's transaction; a repeated source key is ignored.
recordActivity :: ActivityRecord -> Hasql.Transaction.Transaction ()

-- Delete every activity row of one publication (used by erasure).
eraseActivity :: Text -> Hasql.Transaction.Transaction ()

-- Map one committed publication event to its activity row.
eventActivity :: Text -> Int64 -> Maybe PublicationMutation -> PublicationState -> PublicationEvent -> ActivityRecord
```

`recordActivity` uses `INSERT ... ON CONFLICT (publication_id, source_key) DO NOTHING`, following the `jsonb_to_record($1)` parameter style the store already uses. `eventActivity` builds `source_key` `event:<version>`. It takes `actor` and `recorded_at` from the payload and `agent_session` from `RevisionPublishedData`. The revision sequence comes from the payload for publishes and from `state.revisions` for other revision events. The `Maybe PublicationMutation` is `Just` on the live path and `Nothing` in the backfill. It supplies the descriptive details that the event does not carry, as follows.

The `retitled` kind puts the new `title` in `details` when the mutation is present. `label_set` puts the label `name` in `details`; the backfill reads it from `hanmoto.label_names` by `label_id`. `revision_withdrawn` puts `reason` (from the mutation, or from `revision_metadata.withdrawal_reason` in the backfill) and `replacement` in `details`. `revision_published` puts `setCurrent` in `details`. `owner_transferred` puts the new `owner` in `details`. `erased` carries empty details. The backfill passes no mutation, so a backfilled `retitled` row has no title, because past titles are not retained. Record that limit in the ADR.

Wire the live paths in four places. First, in the `persist` callback of `submitPublicationWith` in `Store.hs`, call `recordActivity (eventActivity publicationKey committedVersion (Just mutation) projection event)` immediately after `writePrivateData`. Second, in `writePrivateData`'s `ErasePublication` branch, call `eraseActivity publication` with the other deletions. The order inside the callback is `writePrivateData` first, then `recordActivity`, so the erasure deletes the old rows and then inserts the single `erased` row. Third, in `ShareStore.activateShare` and `ShareStore.revokeShare`, make the `share_facts` insert `RETURNING sequence, publication_id, actor, recorded_at, revision_id, audience, expires_at`. Run a second statement in the same `runTransaction`: `recordActivity` with `source_key` `share:<sequence>`, kind `share_created` or `share_revoked`, and `details` of `{"share": ..., "audience": ..., "expiresAt": ...}`, with `revision_id` the pinned revision or null for follow-current. If the update matched nothing, no fact is returned and nothing is recorded. Never put the token, its digest or the note in activity. Fourth, give `RoleJournal.finishRoleIntent` an extra `UTCTime` argument. When `intent.owner` is `Nothing` and `intent.relations` is non-empty, have it also call `recordActivity` with `source_key` `role:<actor>:<operation>`, kind `role_changed`, `agent_session` from `intent.session`, and `details` `{"changes": intent.relations}`. `RelationChange` already has JSON instances in `Hanmoto.Server.Authority`. Encode them with `toJSON` in `RoleJournal`, because `Activity` takes a `Value` and must not import server modules. Update both callers in `Management.applyRole` to pass `getCurrentTime` (via `liftIO`).

Add the backfill. Put `backfillPublicationActivity :: (Store :> es) => PublicationId -> Eff es (Either PublicationFailure Int)` in `Store.hs` beside `rebuildPublicationProjection`, and reuse its locking, paging and decoding. Fold `projectEvent` over the decoded events so each event's state is available. If the final state is `Erased`, record only the `erased` event's row. Otherwise record every event's row (passing `Nothing` as the mutation), then insert share rows from `hanmoto.share_facts` and role rows from finished `hanmoto.publication_role_intents` (where `result IS NOT NULL`, `intent->>'owner'` is null and the relations array is non-empty). Role rows use `created_at` as `recorded_at`, which is the reservation time and close to when the change was applied. Return the number of rows inserted. The whole backfill for one publication runs in the locked transaction, so it cannot interleave with a live command on that publication.

Add the executable `hanmoto-backfill-activity` to `hanmoto-server/hanmoto-server.cabal`, with `hs-source-dirs: backfill-app` and `main-is: Main.hs`. Its dependencies match the `hanmoto-server` executable's database subset: `hanmoto-core`, `hanmoto-migrations`, `kiroku-store`, `hasql`, `settei` and `optparse-applicative`. It resolves the database connection with `Hanmoto.Migrations.Config.databaseConnectionString` as `hanmoto-server/app/Main.hs` does, refuses to run unless `checkDatabase` reports a compatible database, and lists publication IDs from `hanmoto.publication_state`. It calls `backfillPublicationActivity` for each one and prints one line per publication followed by a total. It exits non-zero if any publication fails, and it continues past failures so one bad stream does not block the rest.

Tests for M1 go in `hanmoto-core/test/PublicationStoreTest.hs` as a new `testCase`. The case creates, retitles, publishes twice (the second with `setCurrent = False`), sets current, labels, withdraws, archives and restores. It asserts the rows in `hanmoto.publication_activity` by `(kind, revision_sequence)` in stream order. It then replays one command with the same operation key and asserts no new row. It deletes all rows, runs `backfillPublicationActivity` twice, and asserts the same kinds appear exactly once, with `retitled` having no title. Finally it erases and asserts exactly one row, `erased`. Extend `hanmoto-server/test/ManagementTest.hs` the same way through the HTTP client: create and revoke a share and change a role, then assert one `share_created`, one `share_revoked` and one `role_changed` row. Also assert that an ownership transfer yields `owner_transferred` and no `role_changed`.

### Milestone 2: serve the activity feed

At the end of this milestone, a manager's UI can page through the feed, filter it by kind, and see the route in the OpenAPI document and the Hurl suite.

In `hanmoto-api/src/Hanmoto/Api/Publication.hs`, add an `ActivityEntry` DTO, along with an `ActivityKindWire` enum whose JSON constructor tags are the snake_case kind strings. Use the same `camelTo2 '_'` options pattern as `PassageState` in that file, with matching `ToSchema` via `fromAesonOptions`. The fields are as follows.

```haskell
data ActivityEntry = ActivityEntry
  { activity :: !Text,            -- decimal activity_id, opaque to clients
    kind :: !ActivityKindWire,
    recordedAt :: !UTCTime,
    actor :: !Text,
    agentSession :: !(Maybe Text),
    revision :: !(Maybe Text),
    sequence :: !(Maybe Int64),
    title :: !(Maybe Text),        -- retitled
    label :: !(Maybe Text),        -- label_set
    reason :: !(Maybe Text),       -- revision_withdrawn
    replacement :: !(Maybe Text),  -- revision_withdrawn
    setCurrent :: !(Maybe Bool),   -- revision_published
    owner :: !(Maybe Text),        -- owner_transferred
    share :: !(Maybe Text),        -- share_created, share_revoked
    audience :: !(Maybe ShareAudience),
    expiresAt :: !(Maybe UTCTime),
    roleChanges :: !(Maybe [RoleChangeView])  -- role_changed
  }
```

`RoleChangeView` is `{ principal :: Text, role :: Text, present :: Bool }`. Map each `RelationChange` stored in `details` to it in the handler. Give `ActivityEntry` the omit-absent `ToJSON` options the file already uses for `PassageResolution`, and correct its derived schema's nullability in the same way that `Hanmoto.Api.OpenApi` corrects `ProbeStatus` if the conformance test shows a mismatch. Add the route to `PublicationRoutes` as follows.

```haskell
activity :: mode :- "activity" :> Credentials (QueryParams "kind" ActivityKindWire :> RelayPage 20 100 :> MultiVerb 'GET '[JSON, ProblemJson] (PageResponses "Publication activity, newest first" ActivityEntry) (PageOutcome ActivityEntry))
```

Use exactly the response alias and result union that `Hanmoto.Api.Page` exports. If the names differ in the tree, follow the tree and note the difference in Surprises & Discoveries. The literal `activity` cannot collide with any sibling capture, because every sibling capture sits below its own literal. Give `ActivityKindWire` a `FromHttpApiData` instance and a `ToParamSchema` instance. Put the `ToParamSchema` instance in `Hanmoto.Api.OpenApi` if it is an orphan.

In `Management.hs`, add the handler. Use `route`, then `parsePublication raw`, then `authorize environment False caller Auth.Manage (Auth.ExistingPublication publication)` before reading anything, as ADR 005 requires. Then call `publicationState` and return the not-found problem (`Hidden`) if the publication is missing or `Erased`. Archived publications remain readable by managers. Then run the keyset query. Add `readActivityPage :: PublicationId -> [ActivityKind] -> PageRequest -> Either CursorError (Statement () (Connection ActivityRow))` to `Hanmoto.Publication.Activity`, built with `paginate` from `relay-pagination-hasql`, over this sort.

```haskell
activitySort :: SortSpec ActivityRow
activitySort =
  SortSpec
    ( KeyColumn "recorded_at" Desc (.recordedAt) timestamptzKey
        :| [KeyColumn "activity_id" Asc (.activityId) int8Key]
    )
```

The base query selects from `hanmoto.publication_activity` where `publication_id` equals the parameter and, when kinds are given, `kind = ANY(...)`, with no `ORDER BY` and no `LIMIT`. Both sort columns are `NOT NULL`, `activity_id` is unique, and the index from M1 matches the order. Run the statement through the existing `db environment` helper with `runTransaction (Tx.statement () statement)`. Map `Left cursorError` to the paginated union's 400 arm using the `cursorRejected` helper that EP-10 provides. Never map it to a 500. The kind filter is not part of the cursor's fingerprint, so a client that changes filters while reusing a cursor gets keyset-consistent but possibly surprising results. Document that clients must restart paging when filters change.

Add `"/v1/publications/{publication}/activity"` to the served-path list in `hanmoto-api/test/OpenApiTest.hs`. Add the route to the problem-media exemption list for paginated routes that EP-9 and EP-10 maintain there. Regenerate `docs/openapi.json` with `just openapi`. Add `tests/api/activity.hurl` and register it in `hurl-workbench.dhall` as a fragment, a workflow and a recipe. The recipe's safety is read-only, but it needs a manager token and a publication ID supplied as variables (`manager_token` and `publication`), following the variable convention EP-9 establishes. It asserts a 200 with `$.edges` and `$.pageInfo`, newest first, a `first=1` page whose `endCursor` fetches a different second entry, a 401 problem document without a token, and a 400 `RelayPageError` with `code == "invalid_cursor"` for `after=garbage`.

Add the conformance test to `hanmoto-server/test/ManagementTest.hs`, following the `testConformance` example EP-10 adds. Seed one publication with at least seven activity rows. To create duplicate timestamps across a page boundary, insert three rows directly into `hanmoto.publication_activity` with the same `recorded_at` and distinct `source_key`s (such as `test:1` to `test:3`). The fetch function calls the typed client with page size 2. The expected rows are read independently by `SELECT ... ORDER BY recorded_at DESC, activity_id ASC`, with a canonical comparator mirroring `activitySort`. Also assert that a caller with only `View` (the fixture's `member` token with a viewer role) receives 403, and that an erased publication's feed returns 404.


## Concrete Steps

Work from the repository root, `/Users/shinzui/Keikaku/bokuno/hanmoto`, inside the Nix development shell (`nix develop`), which provides PostgreSQL, `cabal`, `hurl` and `hurl-workbench`.

Find the next migration number, then build and test M1:

```bash
ls hanmoto-migrations/migrations/application/
cat hanmoto-migrations/migrations/application/manifest
cabal build all
cabal test hanmoto-core:hanmoto-core-postgres
just management-test
```

Expect the new cases to be listed as passing, for example:

```text
  activity is recorded with each committed fact and survives backfill: OK
All 4 tests passed
```

Exercise the backfill against a local database that `just create-database` and `hanmoto-migrate up` have prepared:

```bash
cabal run hanmoto-migrate -- up
cabal run hanmoto-backfill-activity
cabal run hanmoto-backfill-activity
```

The first run prints a line per publication with a positive count and a total. The second run prints the same publications with a count of 0 each, which shows idempotence:

```text
pub_01... 9
pub_01... 4
total 13
```

For M2, regenerate the contract and run the API checks against a running local server:

```bash
just openapi
just openapi-check
cabal test hanmoto-api:hanmoto-api-openapi
just management-test
just api-test
```

`just openapi-check` prints nothing and exits 0 once `docs/openapi.json` is committed. Pass `manager_token` and `publication` to the Hurl run with `--variable` if the recipe needs them, as described in `tests/api/README.md` once EP-9 has written it.


## Validation and Acceptance

M1 is accepted when the following hold. The PostgreSQL store test shows one activity row per committed event in stream order, no row for a replayed operation key or a no-change publish, and exactly one `erased` row after erasure. Two consecutive backfill runs insert each historical fact once. The management test shows `share_created`, `share_revoked` and `role_changed` rows for HTTP share and role operations, and an `owner_transferred` row without a `role_changed` row for a transfer.

M2 is accepted when a manager can read the feed as the following transcript shows, and when the conformance, OpenAPI and Hurl checks pass.

```bash
curl -s -H "Authorization: Bearer $MANAGER" \
  "http://127.0.0.1:8080/v1/publications/$PUB/activity?first=3"
```

```json
{"edges":[{"cursor":"...","node":{"activity":"42","kind":"share_revoked","recordedAt":"2026-11-27T10:05:00Z","actor":"person:...","share":"share_01...","audience":"External"}}, "..."],
 "pageInfo":{"hasNextPage":true,"hasPreviousPage":false,"startCursor":"...","endCursor":"..."}}
```

A viewer's token receives HTTP 403 with `Content-Type: application/problem+json` and `"code":"permission_denied"`. A missing token receives 401 with `"code":"invalid_credentials"`. `?after=garbage` receives 400 with a `RelayPageError` whose `code` is `invalid_cursor`. `?kind=label_set` returns only label entries. `testConformance` reports all six invariants passing over the seeded rows, including the duplicate-timestamp group that spans a page boundary.

The early integration check is the M2 conformance test running against the EP-10 `Page` plumbing through a real Warp server and the scratch database. Run it as soon as the route compiles, before writing the Hurl fragment.


## Idempotence and Recovery

The migration is additive and creates one table and one index. To roll back before deployment, drop the table and remove the manifest line. After deployment, add a new migration instead of editing this one.

Live activity writes cannot duplicate, because each source fact has one `source_key` and inserts ignore conflicts. They also cannot be orphaned, because they share the source fact's transaction. If an activity insert fails, the whole command, share change or role completion rolls back and reports the same error it would for any database failure.

`hanmoto-backfill-activity` is safe to run any number of times, including while the server is serving traffic. Each publication is processed under its stream lock, and repeated rows are ignored. If it is interrupted, run it again. If it reports a failed publication, the other publications are still complete. Investigate the failing stream with `rebuildPublicationProjection`'s error, fix the cause, and re-run.

Erasure is irreversible by design. The activity rows it deletes cannot be restored by the backfill, which writes only the `erased` row for an erased publication.


## Interfaces and Dependencies

Prerequisites: [docs/plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) M1 must be accepted before M2. It provides the relay packages, `Hanmoto.Api.Page` and the conformance example. M1 needs nothing beyond the current tree. [docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md](9-conform-the-management-api-to-the-fleet-http-standards.md) M1, which EP-10 itself requires, provides the error tail and problem catalog used by the new route's 401, 403, 404 and 503 arms. The soft dependency on [docs/plans/11-list-collaborators-share-links-and-labels.md](11-list-collaborators-share-links-and-labels.md) is only a matter of consistency: if it lands first, reuse its share and role wire vocabulary (`ShareAudience` and role names) in `ActivityEntry`.

This plan defines several interfaces that other plans consume. The first is the table `hanmoto.publication_activity` and its `source_key` uniqueness rule. EP-13 M3 adds an `administrative boolean NOT NULL DEFAULT false` column and the `view_granted` kind in its own migration. The second is the module `Hanmoto.Publication.Activity` in `hanmoto-core`, with `ActivityKind`, `ActivityRecord`, `recordActivity`, `eraseActivity`, `eventActivity`, `readActivityPage` and `activitySort`. EP-13 calls `recordActivity` for administrator acts and extends `ActivityKind`. The third is the wire type `ActivityEntry` and the route field `activity` on `PublicationRoutes`, which EP-14 documents in the UI developer guide. The fourth is the executable `hanmoto-backfill-activity`, which EP-14 adds to the deployment's post-migration jobs.

The libraries involved are `hasql` and `hasql-transaction` for statements (the store's existing `jsonb_to_record` style), `relay-pagination-hasql` 0.2.0.0 for `paginate`, `SortSpec`, `timestamptzKey` and `int8Key`, `relay-pagination-servant` for `RelayPage`, and `relay-pagination-conformance` for `testConformance`. Use the versions EP-10 pins, and do not add another cohort.

At completion, write `docs/adr/NNN-project-erasable-publication-activity-with-the-facts-it-describes.md`, where `NNN` is the next free number at that time, following the existing ADR filename and heading convention in `docs/adr/`, which is not a profiled OKF bundle. It records the same-transaction rule, the `source_key` idempotence rule, the erasure rule (descriptive rows deleted, one `erased` row kept), the backfill's limits (no historical titles, role rows timestamped at reservation), and the `Manage` requirement for reading.
