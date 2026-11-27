---
id: 10
slug: catalog-publications-with-relay-pagination-and-caller-capabilities
title: "Catalog publications with Relay pagination and caller capabilities"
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
      at: 2026-11-27T14:20:36Z
      mode: "implement"
      note: "Implement the PostgreSQL catalogs, Relay pagination and caller capabilities"
---

# Catalog publications with Relay pagination and caller capabilities

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A user interface needs three things on its first screens: a page of the publications the signed-in person can reach, a page of one publication's revisions, and enough knowledge of the caller to show only the buttons that will work. Today Hanmoto gives none of these in a usable form. `GET /v1/publications` pages by publication ID with an `after` and `limit` pair, so a UI cannot sort by recent change, filter by state or role, or walk backward. `GET /v1/publications/{publication}/revisions` returns every revision as one unbounded JSON array. Nothing tells the UI who the caller is, whether they may create a publication, or which actions they may take on the publication they opened.

After this plan, a client can do the following. Sending `GET /v1/publications?first=20` with a bearer token returns a Relay connection (a JSON object with `edges`, each holding a `node` and an opaque `cursor`, plus `pageInfo` with `hasNextPage`, `hasPreviousPage`, `startCursor` and `endCursor`). The connection holds publication summaries sorted by most recent change. Passing `after=<endCursor>` continues the walk, and `last` and `before` walk backward. Optional `status`, `relation` and `q` parameters filter by lifecycle state, by the caller's relationship and by title. `GET /v1/publications/{publication}/revisions?first=20` pages revisions newest first. `GET /v1/session` returns the caller's subject, kind, accountable owner and capabilities. `GET /v1/publications/{publication}` returns the publication's summary together with the list of permissions the caller holds on it. Every paginated endpoint is proved by the `relay-pagination-conformance` suite, which walks the endpoint forward and backward and fails if any row is skipped or duplicated.

This is a breaking change to the `list`, `history` and `detail` responses. The service is Experimental, and its only typed consumers are in this repository, so the `hanmoto` command-line tool and the server tests change in the same commits.


## Progress

- [x] 2026-11-27, M1. The live Warp/PostgreSQL suite passed the publication-list conformance walk across tied timestamps, literal wildcard filtering and typed invalid filters. Management tests proved archived visibility. The live perimeter returned the Relay error for an oversized page.
- [x] 2026-11-27, M2. The revision walk passed with both withdrawal filters. A 105-revision fixture verified that the CLI emits one newest-first array across two requests. A scratch upgrade from the preceding migration plan backfilled an existing publication, its revision and an erased tombstone.
- [x] 2026-11-27, M3. The management suite verified owner and viewer capabilities. The disposable Shomei/En/PostgreSQL stack verified the person session, and the live En adapter's one batch matched the individual permission checks.


## Surprises & Discoveries

On 2026-11-27, while drafting, Hackage listed `relay-pagination`, `relay-pagination-servant`, `relay-pagination-hasql` and `relay-pagination-conformance` at version `0.2.0.0`, released 2026-11-18 and tagged `v0.2.0.0` upstream (mori://shinzui/relay-pagination). That is newer than the `0.1.1.0` named in the Relay standard (mori://shinzui/haskell-jitsurei/docs/api-relay-pagination). Version 0.2 adds a strict `totalCount :: Maybe Natural` field to `Connection`. The JSON of an uncounted connection is unchanged. Its `relay-pagination-hasql` requires `hasql >=1.10 && <1.11`, and its `relay-pagination-servant` requires `openapi-hs >=5.0 && <5.1`, `servant-openapi-hs >=5.1 && <5.2` and `http-api-data >=0.6 && <0.8`. Hanmoto already resolves those ranges: `hanmoto-api/hanmoto-api.cabal` names the same OpenAPI cohort, and `cabal.project` pins `http-api-data ==0.7`. The plan therefore pins `^>=0.2.0.0`. See the Decision Log.


The inherited administrator relation also grants `can_erase`. The owned filter uses En’s `direct_erase` permission from [EP-13 M1](13-administer-every-publication-through-an-inherited-en-policy.md), which is now an explicit prerequisite. This keeps publications owned by other principals out of an administrator’s owned listing.

The retained Nix runtime selects the 0.1.1.2 group and rejects an application overlay that shadows that group. Both released cohorts have the same uncounted JSON and OpenAPI shapes. Cabal can select the planned 0.2 cohort while Nix keeps the retained 0.1.1.2 group. See [FRIC-15](../friction-log/15-the-nix-application-scope-selected-the-older-relay-cohort.md).

## Decision Log

- Decision: Depend on the `relay-pagination` 0.2 cohort (`^>=0.2.0.0` for all four packages) instead of the `0.1.1.0` named in the Relay standard and the MasterPlan.
  Rationale: 0.2.0.0 was the current release on Hackage on 2026-11-27. It predates the `cabal.project` index state of 2026-11-24 and fits every bound Hanmoto already resolves. Its only breaking change is the `totalCount` field, which this plan sets to `Nothing`. Choosing the older series would force a later bump for no benefit. Re-check Hackage and the upstream tags before implementing. If a newer series has appeared, follow its changelog and record the choice here.
  Date: 2026-11-27.

- Decision: The catalog keeps one row for every publication that has a projection, including erased tombstones. An erased row has `status = 'erased'`, and its `title`, `owner`, `current_revision` and `current_sequence` are NULL, with `revision_count = 0`. User listings never return erased rows.
  Rationale: [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) removes descriptive metadata on erasure, and the projection in `hanmoto-core/src/Hanmoto/Publication/Revision.hs` already reduces an erased publication to a tombstone. EP-13 lists tombstones to administrators from this same table, so deleting the row would hide the erasure fact.
  Date: 2026-11-27.

- Decision: A paginated route has exactly one 400 body, the released `RelayPageError`. Filter parameters are declared `Lenient`, and the handler turns a bad `status` or `relation` value into a `RelayPageError` with `code = "invalid_filter"` and `parameter` set to the offending name. A `q` longer than 200 characters gets the same treatment.
  Rationale: The Relay standard requires one 400 body per paginated endpoint. A strict servant `QueryParam` would make the EP-9 error formatter answer a problem document for the same status.
  Date: 2026-11-27.

- Decision: `status=archived` adds `Manage` to the permissions the caller must hold. Reading the detail of an archived publication also requires `Manage`.
  Rationale: The initial specification (`docs/initial-spec.md` §3) says only managers can view an archived publication. The current `detail` route checks only `View`, which this plan corrects while it changes that route.
  Date: 2026-11-27.

- Decision: Paged responses include a 500 `InternalFault` problem arm in addition to the 401, 403, 404 and 503 arms listed in the MasterPlan.
  Rationale: EP-9 M1 adds `InternalFault` to the shared `Outcome` so that `failureResponse` is total. A page union without that arm would make the conversion from `Outcome` to the page union partial.
  Date: 2026-11-27.


## Outcomes & Retrospective

Clients can page their accessible publications and revision history and read session and publication capabilities. [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) records the catalog and authorization boundaries. FRIC-15 was resolved with compatible released dependency ranges and the retained Nix selection.


## Context and Orientation

Hanmoto is a Haskell service that publishes HTML files as immutable, versioned revisions. The repository uses six Cabal packages. `hanmoto-api` holds the HTTP contract as Servant types. `hanmoto-core` holds the domain and PostgreSQL storage. `hanmoto-server` holds the handlers and executables. `hanmoto-client` holds the typed client and the `hanmoto` command-line tool. `hanmoto-migrations` holds the SQL migrations. `hanmoto-workers` holds background workers, and this plan does not touch it. Servant is the Haskell library that turns a type describing routes into a server, a client and, through `servant-openapi-hs`, an OpenAPI document. A `NamedRoutes` record is a Haskell record whose fields are routes. A `MultiVerb` is a Servant endpoint whose type lists every status and body it can answer, and a hand-written `AsUnion` instance maps a plain Haskell sum type onto that list.

The management routes are defined in `hanmoto-api/src/Hanmoto/Api/Publication.hs`. `ManagementRoutes` has two fields. `list` is `Credentials (QueryParam "after" Text :> QueryParam "limit" Int :> Reply 'GET "Visible publications" PublicationPage)`. `publication` captures a publication ID and mounts `PublicationRoutes`, whose fields `detail` and `history` return `PublicationView` and `[RevisionView]`. `Credentials` adds the `Authorization` bearer header and an optional `X-En-Biscuit` forwarded proof. `Reply` builds a `MultiVerb` over `Responses` from `hanmoto-api/src/Hanmoto/Api/Result.hs`, where `Outcome` is the result sum. The umbrella record `ServiceApi` in `hanmoto-api/src/Hanmoto/Api.hs` mounts `health` and `management` under `v1/publications`.

The handlers are in `hanmoto-server/src/Hanmoto/Server/Management.hs`. `managementServer` wires `list` to `listPublications`, which calls `Auth.visiblePublications` to ask En for every publication the caller can `View`. It then calls `Store.readVisiblePublications`, which joins that ID array to `hanmoto.publication_state` and `hanmoto.publication_metadata`, keeps only active rows, orders by `publication_id` and applies the cursor and limit. `history` loads the whole projection and sorts its revisions in memory. `route` authenticates the caller and turns the internal `Failure` type into an `Outcome` through `failureResponse`.

Authorization lives in `hanmoto-server/src/Hanmoto/Server/Authority.hs`. The `Authority` record has the fields `authenticate`, `verifyProof`, `check`, `lookup`, `resolveSubject`, `changeRelations`, `checkShare` and `changeShare`. `Permission` is `Create | View | ViewHistory | Publish | Manage | Erase | ShareInternal | ShareExternal`. `Principal` carries a `Subject`, a `PrincipalKind` (`Person`, or `Agent` with the accountable owner) and an optional session. `hanmoto-server/src/Hanmoto/Server/En.hs` implements `check` with En's `POST /v1/check`, `lookup` with paged `POST /v1/lookup` calls, and maps permissions to En names (`can_view`, `can_create` and so on) in `permissionName`. Creation is checked against the En object `publication_policy:hanmoto`, and everything else against `publication:<id>`. En is the relationship-based authorization service (mori://shinzui/en). Its `POST /v1/batch-check` route, defined in `/Users/shinzui/Keikaku/bokuno/en/en-servant/src/En/Check/Api.hs`, takes `{"consistency": ..., "context": ..., "pairs": [{"subject": ..., "permission": ..., "object": ...}]}` and returns `{"decisions": [{"result": "allowed" | "denied" | "conditional", ...}], "checkedAt": ...}` in request order. It rejects a batch larger than the server's `maxBatchSize`. Hanmoto's existing `fullyConsistent` pair list and `readDecision` parser in `En.hs` already speak this wire. The test fixture authority is built inline in `hanmoto-server/test/ManagementTest.hs` (around line 85) from an in-memory role map. The live-En case `exerciseEn` in `hanmoto-server/test/EnAcceptance.hs` runs when `HANMOTO_TEST_EN_URL` and `HANMOTO_TEST_EN_KEY` are set.

Storage lives in `hanmoto-core/src/Hanmoto/Publication/Store.hs`. Each publication is one Keiro event stream named `publication-<publication id>`, stored in the `kiroku` schema. Kiroku is the event store, and its `kiroku.streams` table has `stream_name` and `created_at` columns. In `submitPublicationWith`, the `persist` callback runs inside the append transaction. It calls `writeProjection` (which upserts `hanmoto.publication_state` with the new `PublicationState` as JSON), `writePrivateData` (descriptive rows) and `advanceReferences` (blob references), then writes the receipt. `rebuildPublicationProjection` replays a whole stream and also calls `writeProjection`. `PublicationState`, defined in `hanmoto-core/src/Hanmoto/Publication/Revision.hs`, has the fields `status` (`Active`, `Archived` or `Erased`), `owner`, `current`, `lastSequence`, `revisions` (a map from revision ID text to `RevisionRecord`), `labels`, `lastActor` and `lastChangedAt`. `RevisionRecord` has `revisionId`, `sequence`, `digest`, `blobs`, `author`, `agentSession`, `publishedAt` and `withdrawnAt`. `projectEvent` sets `lastChangedAt` to the event timestamp on every event and reduces an erased publication to a tombstone with no owner, revisions or labels. Both types use generic aeson encodings, so JSON keys equal the field names and the status is encoded as `"Active"`, `"Archived"` or `"Erased"`. Title and description live in `hanmoto.publication_metadata.details`, and revision messages in `hanmoto.revision_metadata.details`. Both are erasable rows that erasure deletes.

Migrations are numbered SQL files in `hanmoto-migrations/migrations/application/` (currently `0001` to `0006`), listed in order in that directory's `manifest` file. `hanmoto-migrations/test-support/Hanmoto/Migrations/TestSupport.hs` provides `withHanmotoSuite`, which migrates a throwaway database with Kiroku, Keiro and the application migrations, in that order, for each test suite. The command-line tool `hanmoto` is `hanmoto-client/app/Main.hs`. Its `revisions` command calls `api.history`. No CLI command calls `list`. The server test `hanmoto-server/test/ManagementTest.hs` calls `serviceClient.management.list ... Nothing (Just 1)` near line 174 and reads `details.title` from `detail`.

Relay pagination is the standard set by mori://shinzui/haskell-jitsurei/docs/api-relay-pagination. The `RelayPage defaultSize maximumSize` combinator from `relay-pagination-servant` declares `first`, `after`, `last` and `before` and validates them before the handler runs, so the handler receives a `PageRequest`. `relay-pagination-hasql` provides `paginate :: SortSpec row -> PageRequest -> Snippet -> Decoders.Row row -> Either CursorError (Statement () (Connection row))`. A `SortSpec` is a non-empty list of `KeyColumn`s, each with a trusted SQL column expression, a direction, a Haskell extractor and a key codec (`int8Key`, `textKey`, `uuidKey`, `boolKey` or `timestamptzKey`). The last key must be unique, and every key column must be `NOT NULL`. A `Snippet` is the base query, which has filters but no `ORDER BY`, `LIMIT` or cursor logic. `relay-pagination-conformance` provides `testConformance`. The runnable reference is `/Users/shinzui/Keikaku/bokuno/relay-pagination/examples/members-server/src/Example/Members/` (`Api.hs`, `Query.hs`, `Handler.hs`, including its `cursorRejected` helper). The error, OpenAPI and route rules come from mori://shinzui/haskell-jitsurei/docs/api-servant-routes, mori://shinzui/haskell-jitsurei/docs/api-rfc9457-problem-details and mori://shinzui/haskell-jitsurei/docs/api-openapi-from-types.

Relevant ADRs: [ADR 001](../adr/001-compose-one-postgresql-migration-plan.md) puts application tables in the `hanmoto` schema and runs one composed migration plan, with Kiroku before the application migrations, which is why a migration can read `kiroku.streams`. [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) commits projections, erasable rows and receipts in the event's transaction and erases descriptive rows, which is why the catalog writers run inside `persist` and clear titles on erasure. [ADR 005](../adr/005-gate-management-on-publication-authority.md) makes En lookup the only source of identifiers eligible for title projection or paging and uses `check` for object detail, which is why the list intersects En lookup with the catalog and why capabilities come from En. No ADR yet records how listings are paged. This plan adds one.

This plan's coordination context is [MasterPlan 2](../masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md). It depends on EP-9 M1, the first milestone of [docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md](9-conform-the-management-api-to-the-fleet-http-standards.md). That milestone adds an `InternalFault` 500 arm to `Outcome` and `Responses`, a problem catalog in `Result.hs` with one entry per `code` holding its status and stable title, and servant error formatters that render problem documents. Later EP-9 milestones add the OpenAPI conformance tests in `hanmoto-api/test/OpenApiTest.hs` (an exact served-path list, declared errors, problem media), a bearer security scheme, stable `operationId`s, a sorted `docs/openapi.json`, and the Hurl workspace `hurl-workbench.dhall` with `tests/api/publications.hurl`. If those later milestones are not yet merged when you reach a step that extends them, make the in-process change and leave the Hurl or conformance-test addition as a recorded handoff in Progress.


## Plan of Work

The work has three milestones. Each ends with green tests and a regenerated OpenAPI document.

### Milestone 1: catalog and Relay plumbing on the publication list

This milestone adds a list-friendly projection, the shared Relay plumbing that EP-11, EP-12 and EP-13 reuse, and the new list route. At the end, `GET /v1/publications` is a Relay connection and the conformance suite proves it.

Add a migration with the next free number (likely `hanmoto-migrations/migrations/application/0007-publication-catalog.sql`) and append it to `manifest`. Re-check the number when you write the file, because EP-11 and EP-12 also add migrations. The migration creates `hanmoto.publication_catalog` with these columns: `publication_id text PRIMARY KEY`, `title text` (NULL only for erased rows), `status text NOT NULL CHECK (status IN ('active', 'archived', 'erased'))`, `owner text`, `created_at timestamptz NOT NULL`, `updated_at timestamptz NOT NULL`, `current_revision text`, `current_sequence bigint` and `revision_count bigint NOT NULL`. It adds `CREATE INDEX publication_catalog_updated_desc_id_asc ON hanmoto.publication_catalog (updated_at DESC, publication_id ASC)`. The same file backfills existing rows from `hanmoto.publication_state` and `hanmoto.publication_metadata`:

- `status` is the lower-cased `state->>'status'`.
- `owner` is `state->>'owner'`.
- `updated_at` is `(state->>'lastChangedAt')::timestamptz`.
- `current_revision` is `state->>'current'`.
- `current_sequence` is the `sequence` of that entry in `state->'revisions'`.
- `revision_count` is the number of keys in `state->'revisions'`.
- `title` is `details->>'title'`, or NULL when the status is `erased`.
- `created_at` is `kiroku.streams.created_at` for `stream_name = 'publication-' || publication_id`.

The insert uses `ON CONFLICT (publication_id) DO NOTHING`. Before relying on the stream-name join, run `SELECT stream_name FROM kiroku.streams WHERE stream_name LIKE 'publication-%' LIMIT 3` on a database migrated by the test suite to confirm the naming. If the join can miss, fall back first to the earliest `publishedAt` in the revisions map and then to `lastChangedAt`, and record which approximation shipped in Surprises & Discoveries. New rows written by the service get an exact `created_at`, because the creation event's timestamp is the `lastChangedAt` of the first projection.

In `hanmoto-core/src/Hanmoto/Publication/Store.hs`, add `writeCatalog :: Text -> PublicationState -> Tx.Transaction ()`. It upserts the row from the new state and, for the title, from `hanmoto.publication_metadata` as it stands in the same transaction. It sets `created_at` only on insert, using `state.lastChangedAt`. On erasure it writes the tombstone values from the Decision Log. Call it in `persist` immediately after `writePrivateData`, so that retitle and erase see the updated or deleted metadata, and in `rebuildPublicationProjection` after `writeProjection`. Do not call it on the no-change receipt path, which writes no projection.

Add the Relay dependencies. In `hanmoto-api/hanmoto-api.cabal`, add `relay-pagination ^>=0.2.0.0` and `relay-pagination-servant ^>=0.2.0.0`. In `hanmoto-core/hanmoto-core.cabal` (library), add `relay-pagination-hasql ^>=0.2.0.0`, plus `hasql-dynamic-statements` if `Snippet` is not re-exported. In the new `hanmoto-server` test suite, add `relay-pagination-conformance ^>=0.2.0.0`. Re-verify the versions first:

```bash
for p in relay-pagination relay-pagination-servant relay-pagination-hasql relay-pagination-conformance; do curl -s -H 'Accept: application/json' https://hackage.haskell.org/package/$p/preferred; echo; done
git -C /Users/shinzui/Keikaku/bokuno/relay-pagination tag --sort=-creatordate | head -3
```

The packages must also build inside `nix develop`. The Nix shell takes Haskell packages from the shared registry through `nix/haskell.nix`. If `cabal build` cannot resolve the packages in the shell, record friction under this plan and follow the registry's documented way of adding a Hackage package rather than adding a local path.

Create `hanmoto-api/src/Hanmoto/Api/Page.hs` and add it to `exposed-modules`. It defines the following:

```haskell
type PageResponses (description :: Symbol) a =
  '[ Respond 200 description (Connection a),
     Respond 400 "Invalid pagination or filter" RelayPageError,
     RespondAs ProblemJson 401 "Authentication required" Problem,
     RespondAs ProblemJson 403 "Permission required" Problem,
     RespondAs ProblemJson 404 "Publication or revision unavailable" Problem,
     RespondAs ProblemJson 500 "Internal fault" Problem,
     RespondAs ProblemJson 503 "Dependency unavailable" Problem
   ]

data PageOutcome a
  = PageOk !(Connection a)
  | PageInvalid !RelayPageError
  | PageUnauthenticated !Problem
  | PageForbidden !Problem
  | PageNotFound !Problem
  | PageInternal !Problem
  | PageUnavailable !Problem

type Paged method description a = MultiVerb method '[JSON, ProblemJson] (PageResponses description a) (PageOutcome a)

fromOutcome :: Outcome (Connection a) -> PageOutcome a
invalidFilter :: Text -> Text -> RelayPageError   -- parameter, message; code "invalid_filter"
```

Copy the descriptions of the shared arms from the `Responses` alias that EP-9 leaves in `Result.hs`. Write the `AsUnion (PageResponses d a) (PageOutcome a)` instance by hand with the exhaustiveness witness clause, as the Servant standard requires. `fromOutcome` maps `BadRequest` to `PageInvalid` (`code` from the problem, `parameter = Nothing`). Any arm the page union lacks, such as 409 or 413, becomes `PageInternal`, because no list operation produces those statuses.

In `hanmoto-api/src/Hanmoto/Api/Publication.hs`, add the DTOs. They derive `FromJSON`, `ToJSON` and `ToSchema` the same way as the existing DTOs in that module.

```haskell
data CurrentRevisionSummary = CurrentRevisionSummary
  { revision :: !Text, sequence :: !Int64, viewerUrl :: !Text }

data PublicationSummary = PublicationSummary
  { publication :: !Text,
    title :: !Text,
    description :: !(Maybe Text),
    status :: !Text,              -- "active" or "archived" in user listings
    owner :: !(Maybe Text),
    createdAt :: !UTCTime,
    updatedAt :: !UTCTime,
    current :: !(Maybe CurrentRevisionSummary),
    revisionCount :: !Int64
  }

data PublicationStatusFilter = StatusActive | StatusArchived     -- wire "active" | "archived"
data PublicationRelationFilter = AnyRelation | Owned | Managed | Editable  -- wire "any" | "owned" | "managed" | "editable"
```

Give the two filter types `FromHttpApiData`, `ToHttpApiData` and `ToParamSchema` instances that accept exactly the lower-case wire words. Place the `ToParamSchema` instances in `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`, where the OpenAPI standard puts orphan instances. Replace the `list` field with:

```haskell
list ::
  mode
    :- Credentials
         ( RelayPage 20 100
             :> QueryParam' '[Optional, Lenient] "status" PublicationStatusFilter
             :> QueryParam' '[Optional, Lenient] "relation" PublicationRelationFilter
             :> QueryParam' '[Optional, Lenient] "q" Text
             :> Paged 'GET "Visible publications" PublicationSummary
         )
```

Literal routes stay before the `publication` capture in `ManagementRoutes`. Delete `PublicationPage` and, once `detail` moves in M3, `PublicationView`. Until M3 lands, keep `PublicationView` for `detail`. Add `import Relay.Pagination.Servant.OpenApi ()` to `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`, the single place the standard allows it.

In `hanmoto-server/src/Hanmoto/Server/Authority.hs`, generalize `visiblePublications` to take the permission. Keep the proof verification it does today, and export `visiblePublicationsWith :: Authority -> VerifiedCaller -> Permission -> IO (Either AuthorityFailure (Set PublicationId))`. In `hanmoto-core/src/Hanmoto/Publication/Store.hs`, replace `readVisiblePublications` with `listCatalog`. It takes the allowed IDs, a status, an optional title fragment, a `PageRequest` and the viewer base, and returns `Either CursorError (Eff es (Connection CatalogRow))`, or an equivalent shape that keeps cursor rejection separate from database failure. It uses a `SortSpec` of `KeyColumn "c.updated_at" Desc ... timestamptzKey :| [KeyColumn "c.publication_id" Asc ... textKey]`. Its base `Snippet` is `SELECT c.*, m.details->>'description' FROM hanmoto.publication_catalog c LEFT JOIN hanmoto.publication_metadata m USING (publication_id) WHERE c.publication_id = ANY(<allowed text[] param>) AND c.status = <param>`. When `q` is present, it adds `AND c.title ILIKE '%' || <escaped param> || '%'`. Escape `\`, `%` and `_` in the Haskell value before binding it, and append `ESCAPE '\'`. All values are parameters, and nothing user-supplied enters SQL text. Run the statement through `Tx.statement () statement` inside `runTransaction`.

In `hanmoto-server/src/Hanmoto/Server/Management.hs`, rewrite `listPublications`. A filter that failed to parse becomes `PageInvalid (invalidFilter name message)`. The default status is `active` and the default relation is `any`. Compute the permission set as the relation's permission (`any` is `View`, `owned` is `Own` mapped to En’s `direct_erase`, `managed` is `Manage`, `editable` is `Publish`), plus `Manage` when the status is `archived`. Look up each permission with `visiblePublicationsWith` and intersect the sets. A `CursorError` from `paginate` becomes `PageInvalid` through a `cursorRejected` helper like the reference example's, with `code = "invalid_cursor"`. Build each `PublicationSummary` with the existing `viewerUrl`, and set `totalCount = Nothing` on the returned `Connection`.

Update `hanmoto-server/test/ManagementTest.hs` near line 174. Call `list` with a `first = 1` page request and the three filters set to `Nothing`, then assert the single edge's node ID and `pageInfo.hasNextPage == False`. Add an archived assertion: after archiving, the default list omits the publication, the owner sees it with `status = archived`, and a member without `Manage` does not.

Add a new test suite `hanmoto-server-pagination` to `hanmoto-server/hanmoto-server.cabal` with `main-is: PaginationTest.hs`. Model its dependencies on `hanmoto-server-management`, and add `relay-pagination-conformance`. Inside `withHanmotoSuite`, it inserts about 45 catalog rows (with matching `publication_metadata` rows) directly by SQL. Three groups of rows share one `updated_at` value, and at least one group crosses the 20-row default page boundary. The test starts the application with Warp on an ephemeral port, using a fixture `Authority` whose `authenticate` accepts one token and whose `lookup` returns every seeded ID. It then calls `testConformance` with the typed client as the `FetchPage`. The expected rows come from a comparator that mirrors the `SortSpec`: `comparing (Down . (.updatedAt)) <> comparing (.publication)`. Add a second case that checks the `q` filter returns only matching titles in canonical order, and a third that checks `status=bogus` answers 400 with `code` `invalid_filter`.

Add the `list` path's expectations to `hanmoto-api/test/OpenApiTest.hs`. The 400 response's content must be keyed `application/json` and reference the `RelayPageError` schema, and the `first`, `after`, `last` and `before` parameters must be present. If EP-9's problem-media test exists, add `list` to its named exemptions. Regenerate the artifact. In `tests/api/publications.hurl`, add unauthenticated blocks: `GET /v1/publications?first=500` answers 400 with `jsonpath "$.code" == "page_size_too_large"`, and `GET /v1/publications` with no token answers 401 with `Content-Type` `application/problem+json`. Add an opt-in authenticated block that reads `{{token}}` and asserts `$.pageInfo.hasNextPage` exists.

Write the ADR "Page listings over a PostgreSQL catalog intersected with En lookup" with the next free number in `docs/adr/` (likely `009-...`), following the format of the existing files, such as [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md). It records the catalog as a projection committed with events, the En-lookup intersection, the sort key, the one-400-body rule with `invalid_filter`, the tombstone rows, and the known cost: En lookup returns every visible ID before PostgreSQL pages them.

### Milestone 2: paginated revision history

This milestone moves revision history onto the same plumbing. At the end, `GET /v1/publications/{publication}/revisions` is a Relay connection newest first, and the CLI walks every page.

Add a migration (likely `0008-publication-revisions.sql`) that creates `hanmoto.publication_revisions` with these columns: `publication_id text NOT NULL`, `sequence bigint NOT NULL`, `revision_id text NOT NULL`, `digest text NOT NULL`, `author text NOT NULL`, `agent_session text`, `published_at timestamptz NOT NULL`, `withdrawn_at timestamptz`, a `PRIMARY KEY (publication_id, sequence)` and `UNIQUE (publication_id, revision_id)`. The primary key's btree serves the `sequence DESC` keyset within one publication. Backfill it from `jsonb_each(state->'revisions')` in `hanmoto.publication_state` with `ON CONFLICT DO NOTHING`. Erased publications have an empty revisions map, so they contribute nothing.

In `Store.hs`, add `writeRevisionCatalog :: Text -> Domain.PublicationEvent -> PublicationState -> Tx.Transaction ()`. On `RevisionPublished` it inserts the new revision from the state's record. On `RevisionWithdrawn` it updates `withdrawn_at`. On `PublicationErased` it deletes the publication's rows. Call it in `persist` next to `writeCatalog`. In `rebuildPublicationProjection`, delete the publication's rows and reinsert them from the rebuilt state.

Add `listRevisions`. It has one `KeyColumn "r.sequence" Desc ... int8Key`, which is unique because the base query fixes `publication_id`. Its base query left-joins `hanmoto.revision_metadata` for the message and filters `withdrawn_at IS NULL` when the caller excludes withdrawn revisions. Change `history` in `PublicationRoutes` to `"revisions" :> Credentials (RelayPage 20 100 :> QueryParam' '[Optional, Lenient] "includeWithdrawn" Bool :> Paged 'GET "Revision history" RevisionView)`. The default for `includeWithdrawn` is `True`, matching today's behavior of returning every revision. The handler keeps the existing `ViewHistory` authorization, maps an unknown or erased publication to `PageNotFound` with the existing `publication_unavailable` problem, and builds each `RevisionView` with the existing `viewerUrl`. The existing literal-then-capture order of `history` (`"revisions"`) and `revision` (`"revisions" :> Capture`) is unchanged.

Update the `revisions` command in `hanmoto-client/app/Main.hs`. Without `--label`, it requests pages of 100 with `first`, follows `endCursor` while `hasNextPage` is true, and prints one JSON array of all nodes, so its output keeps today's shape. Add a conformance case to `PaginationTest.hs`: seed 45 revisions on one publication by SQL, walk them, and include withdrawn rows in both filter modes. Extend `ManagementTest.hs` wherever it reads `history`, add the path to the OpenAPI test, regenerate the artifact, and add a Hurl block asserting a 401 problem for an unauthenticated history request.

### Milestone 3: session and capabilities

This milestone tells a UI who the caller is and what they may do. At the end, `GET /v1/session` and the new `GET /v1/publications/{publication}` body are served, and both capability lists come from En.

In `hanmoto-server/src/Hanmoto/Server/Authority.hs`, add a field `checkMany :: !(Principal -> [(Permission, Resource)] -> IO (Either AuthorityFailure [Bool]))` to `Authority`. It returns decisions in request order, and a conditional decision counts as `False`, as `readDecision` already does. Set it in `unavailableAuthority`. In `hanmoto-server/src/Hanmoto/Server/En.hs`, implement it in `bindEn` with one `POST /v1/batch-check` call. The call uses `fullyConsistent`, one pair per item built with the same object and permission mapping as `check`, and a parser that requires exactly as many decisions as pairs. Any other count is `AuthorityUnavailable`. Add `checkMany` to the fixture authority in `ManagementTest.hs` by mapping its existing `hasRole` logic, and to any other `Auth.Authority { ... }` construction (`grep -rn "Auth.Authority" hanmoto-server` finds them). Extend `exerciseEn` in `hanmoto-server/test/EnAcceptance.hs` with one `checkMany` call whose decisions must equal the individual `check` results already asserted there.

Create `hanmoto-api/src/Hanmoto/Session/Api.hs`, a domain-first vertical slice, with these types:

```haskell
data SessionView = SessionView
  { subject :: !Text,              -- "user_…", "agent:user_…" as Hanmoto records principals
    kind :: !Text,                 -- "person" | "agent"
    accountableOwner :: !(Maybe Text),
    capabilities :: ![Text]        -- this plan defines "create_publication"
  }

data SessionRoutes mode = SessionRoutes
  { current :: mode :- Credentials (Reply 'GET "The authenticated caller" SessionView) }
```

Mount it in `hanmoto-api/src/Hanmoto/Api.hs` as `session :: mode :- "v1" :> "session" :> NamedRoutes SessionRoutes`. Implement it in `hanmoto-server/src/Hanmoto/Session/Handler.hs` using the same authentication path as `route` in `Management.hs`. Export `route`, or move it to a small shared module if exporting it would create an import cycle. `create_publication` is present when `checkMany` allows `Create` on `NewPublication` for a freshly generated publication ID, because the En binding checks `publication_policy:hanmoto` regardless of the ID. Format `subject` the way `subjectText` in `Management.hs` already formats it for audit fields.

Change `detail` to answer `PublicationDetail { summary :: PublicationSummary, capabilities :: [Text] }`. Read the summary from the catalog by ID through a `readCatalogRow` statement in `Store.hs`. Keep the current authorization order: `View` is checked first and honors a forwarded proof in scope. An archived publication additionally requires `Manage`, and an erased one is `publication_unavailable`. Compute the capabilities with one `checkMany` call over `View`, `ViewHistory`, `Publish`, `Manage`, `Erase`, `ShareInternal` and `ShareExternal` on the publication. Return the allowed names in that order, without the `can_` prefix (`view`, `view_history`, `publish`, `manage`, `erase`, `share_internal`, `share_external`), as the MasterPlan fixes. Delete `PublicationView`, and update the `details.title` assertions in `ManagementTest.hs` to `details.summary.title`. Add assertions that the owner's capabilities include `erase` and that a viewer's are exactly `["view"]`.

Document the unknown-capability rule in the Haddock comments of both `capabilities` fields: clients must ignore names they do not recognize. Add `/v1/session` to the OpenAPI served-path list, regenerate, and add Hurl blocks. Unauthenticated, the session route answers 401 problem+json. With the opt-in `{{token}}`, `$.capabilities` is a collection.


## Concrete Steps

Run everything from the repository root inside the development shell:

```bash
cd /Users/shinzui/Keikaku/bokuno/hanmoto
nix develop
```

Confirm that the EP-9 M1 prerequisite is present before starting. The `InternalFault` constructor must exist:

```bash
grep -n "InternalFault" hanmoto-api/src/Hanmoto/Api/Result.hs
```

Build and test after each milestone:

```bash
cabal build all
cabal test hanmoto-api:hanmoto-api-openapi
cabal test hanmoto-server:hanmoto-server-management
cabal test hanmoto-server:hanmoto-server-pagination
cabal test hanmoto-core:hanmoto-core-postgres
just openapi
just openapi-check
```

A passing conformance run prints Tasty lines like these:

```text
publication list
  conformance: forward, backward, determinism, page info: OK
  title filter keeps canonical order:                      OK
  unknown status answers invalid_filter:                   OK
All 3 tests passed
```

To run the Hurl suite against a local server, follow `docs/user/operate-standalone.md` to start `hanmoto-server` with its Shomei and En settings, then run:

```bash
just api-test http://127.0.0.1:8080
```

To run the live-En acceptance of `checkMany`, point the management suite at an En test tenant. The suite switches modes on these variables:

```bash
HANMOTO_TEST_EN_URL=http://127.0.0.1:8081 HANMOTO_TEST_EN_KEY=<writer key> cabal test hanmoto-server:hanmoto-server-management
```

To inspect the backfill on a scratch database, migrate one with `hanmoto-migrate` as described in `docs/user/operate-standalone.md`, then run:

```bash
psql -X -c "SELECT status, count(*), min(created_at) <= min(updated_at) AS ordered FROM hanmoto.publication_catalog GROUP BY status"
```


## Validation and Acceptance

M1 is accepted when four things hold. First, `cabal test hanmoto-server:hanmoto-server-pagination` passes `testConformance` over seeded rows that include duplicate `updated_at` groups crossing a page boundary. Second, `cabal test hanmoto-server:hanmoto-server-management` shows the visible publication in a Relay page and the archived behavior described in Milestone 1. Third, the OpenAPI test shows `list` with the four Relay parameters and a `RelayPageError` 400. Fourth, against a running server, this request answers HTTP 400 with a body whose `code` is `page_size_too_large`:

```bash
curl -s -i 'http://127.0.0.1:8080/v1/publications?first=500'
```

It answers 400 before authentication because the combinator validates first. The migration must also backfill: after migrating a database that already holds publications, every row of `hanmoto.publication_state` has a matching catalog row.

M2 is accepted when the revision conformance case passes and `hanmoto revisions <publication>` prints every revision of a publication with more than 100 revisions as one JSON array, newest first.

M3 is accepted when two requests behave as follows. `GET /v1/session` with an owner token answers 200 with `kind` `person` and `capabilities` containing `create_publication`. `GET /v1/publications/{publication}` with a viewer token answers `capabilities` exactly `["view"]`. The live-En run of the management suite must show `checkMany` agreeing with the individual `check` decisions.

For every milestone, `just openapi-check` must report no difference after regeneration. Breaking-change evidence is acceptable acceptance: the old `after` and `limit` query parameters must no longer appear in `docs/openapi.json`.


## Idempotence and Recovery

The migrations are append-only files in the composed migration plan. They create tables and indexes once, and their backfills use `ON CONFLICT DO NOTHING`. If a backfill must be corrected before release, change the SQL in an unreleased migration. After a migration has run anywhere shared, add a new migration instead of editing it. The catalog writers are upserts keyed by publication ID, or by publication ID and sequence. They run inside the append transaction, so a failed or rolled-back append leaves no catalog change. Retrying a command with the same operation key replays the receipt and writes nothing. If the catalog is ever found to have drifted, `rebuildPublicationProjection` rewrites both catalog tables from the locked stream, and it can be run per publication. Tests use throwaway databases from `withHanmotoSuite` and need no cleanup. The Hurl blocks added here are read-only.


## Interfaces and Dependencies

This plan requires the accepted EP-9 M1 of [docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md](9-conform-the-management-api-to-the-fleet-http-standards.md): `Outcome` with an `InternalFault` arm and the problem catalog in `hanmoto-api/src/Hanmoto/Api/Result.hs`. New problem codes, if any, are added to that catalog and never built by hand. EP-9's OpenAPI tests and Hurl workspace are soft dependencies.

The new dependencies are `relay-pagination`, `relay-pagination-servant`, `relay-pagination-hasql` and `relay-pagination-conformance`, all `^>=0.1.1.2 || ^>=0.2.0.0` (mori://shinzui/relay-pagination), verified as described in Milestone 1.

This plan defines the following interfaces, which later plans consume unchanged. `Hanmoto.Api.Page` provides `PageResponses`, `PageOutcome`, `Paged`, `fromOutcome` and `invalidFilter`, used by EP-11, EP-12 and EP-13. The table `hanmoto.publication_catalog`, with the columns and index above, written only by `writeCatalog` in `Hanmoto.Publication.Store`, is read by EP-13 for administrator listings. `Hanmoto.Publication.Store.listCatalog` is likewise reused by EP-13, which passes its own status set. The table `hanmoto.publication_revisions` stores the paged revision history. `Hanmoto.Server.Authority.checkMany` and `visiblePublicationsWith` are new authority functions. `Hanmoto.Session.Api.SessionView`, whose `capabilities` gains `administer` from EP-13, is the session read. `Hanmoto.Api.Publication.PublicationSummary` and `PublicationDetail` are the publication DTOs, and their capability names are fixed by the MasterPlan.

Consumers inside this repository that must change in the same commits are `hanmoto-client/app/Main.hs` (`revisions`), `hanmoto-server/test/ManagementTest.hs` (`list`, `detail`, `history`) and `docs/openapi.json`. [MasterPlan 1](../masterplans/1-bootstrap-the-hanmoto-publication-service.md) EP-4 and EP-6 also edit `Publication.hs` and `Management.hs`, so rebase on their latest work before each milestone.
