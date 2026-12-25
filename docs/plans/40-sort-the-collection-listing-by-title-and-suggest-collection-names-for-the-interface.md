---
id: 40
slug: sort-the-collection-listing-by-title-and-suggest-collection-names-for-the-interface
title: "Sort the collection listing by title and suggest collection names for the interface"
kind: exec-plan
created_at: 2026-12-25T20:10:22Z
intention: "intention_01maqd66rxey8sbvznyq2qkcwn"
provenance:
  created_by:
    model: "claude-opus-5-6"
    harness: "claude-code"
    at: 2026-12-25T20:10:22Z
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T20:25:01Z
      mode: "implement"
      note: "Implement and verify collection title paging, ranked suggestions and interface guidance."
---

# Sort the collection listing by title and suggest collection names for the interface

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

The Hanmoto interface needs to show every collection a person can use, and to complete a collection's name while they type it. A collection is a named group of publications that share role holders. The interface needs both for a collections page and for the picker in "New publication" and "Move to collection".

Listing already works. `GET /v1/collections` pages every active collection the caller may view, and an administrator sees all of them. It only sorts by most recently updated, which is awkward for browsing by name. Its `q` filter returns matches in that same order with full summaries, which makes it a poor fit for a picker.

After this plan `GET /v1/collections?sort=title` walks the same collections from A to Z. The new `GET /v1/collections/suggestions?q=boa` returns a short, ranked list of names. Both obey the existing visibility rule: a name appears only if the caller may view that collection.

```bash
curl -sS "$HANMOTO_URL/v1/collections?sort=title&first=50" -H "Authorization: Bearer $HANMOTO_TOKEN"
curl -sS "$HANMOTO_URL/v1/collections/suggestions?q=boa&relation=editable" -H "Authorization: Bearer $HANMOTO_TOKEN"
```

The second request answers with titles that start with the text first, then titles with a later word that starts with it, then other matches:

```json
{"suggestions":[
  {"collection":"col_…","title":"Board reviews","owner":"user_…"},
  {"collection":"col_…","title":"Annual board pack","owner":"user_…"},
  {"collection":"col_…","title":"Keyboard research","owner":"user_…"}],
 "hasMore":false}
```


## Progress

- [x] (2026-12-25) M1 — Both collection orders passed forward and backward walks over 45 rows. The management and pagination suites confirmed `invalid_filter` for an unknown sort and `invalid_cursor` for a title cursor in update order. The full build, OpenAPI suite and regenerated schema check passed.
- [x] (2026-12-25) M2 — The management suite verified ranking, literal matching, recent results, visibility, deletion and 400/401 responses. All 18 pagination tests and 15 OpenAPI tests passed, including tied suggestions, exact limits and both schemas. The full build and `just openapi-check` passed.
- [x] (2026-12-25) M3 — All 13 perimeter requests and the authenticated interface journeys passed, including the collection recipe, CLI, schema-order and Chromium checks. The API workspace, both documentation bundles and formatting passed validation. ADR 011 records both orderings and the bounded picker.


## Surprises & Discoveries

- The derived OpenAPI schema for `limit` advertised the full machine integer range. The generator now publishes the handler’s bounds and default while preserving the lenient `Int` parameter. The OpenAPI suite checks all three values and the absence of cursor parameters.
- The listing half of the request already existed. `listCollections` shipped with [plan 36](36-create-and-govern-collections-through-the-management-api.md), so this plan extends it.


## Decision Log

- Decision: Extend `GET /v1/collections` with a sort instead of adding another listing route, and keep results limited to collections the caller may view.
  Rationale: The user chose this on being shown the existing route. [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) allows titles to be read only after a visibility check, so revealing every name to every member was offered and not chosen.
  Date: 2026-12-25

- Decision: Serve autocomplete from its own route, `GET /v1/collections/suggestions`, without pagination.
  Rationale: A picker needs relevance order and small rows. Relevance depends on the query, so it does not fit the listing's cursors, and a user narrows a long result by typing more. `hasMore` tells the interface to say so. `suggestions` can never be a collection identifier, because those start with `col_`.
  Date: 2026-12-25

- Decision: A blank or missing `q` returns the most recently updated collections.
  Rationale: The picker can then show useful choices as soon as it opens, using the same request.
  Date: 2026-12-25

- Decision: Sort on the first 100 characters of the trimmed, lowercased title, then on the identifier, using the database's default collation.
  Rationale: Titles have no length limit and the cursor carries the sort value in a URL, so the value must be bounded. The identifier breaks ties, which keeps the walk complete. PostgreSQL must compute the value, because Haskell's lowercasing can differ from the database's. A fixed collation would add a dependency on how each deployment's PostgreSQL was built.
  Date: 2026-12-25

- Decision: Add no migration, index or PostgreSQL extension.
  Rationale: Both queries first narrow to the identifiers En returned, through the primary key, then sort or match that set. A title index would not serve a substring match, and a trigram extension would need privileges on every deployment. Revisit this if a measured request is slow.
  Date: 2026-12-25

- Decision: Leave the `hanmoto` CLI's flags and output unchanged.
  Rationale: The request is for the interface. The CLI call site only needs the new argument to compile.
  Date: 2026-12-25


## Outcomes & Retrospective

Completed on 2026-12-25. Both requests use the same authorization lookup and active collection filter. The listing preserves existing update cursors and uses a bounded PostgreSQL key for title cursors. Suggestions use the full title for ranking. The generated contract and [interface guide](../user/build-a-management-interface.md#build-collection-screens) describe how to request editable destinations. The change requires no migration and preserves the CLI flags and output.

The live collection recipe found the renamed fixture by ID through both requests, using local builds of mori://shinzui/shomei and mori://shinzui/en. [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) records the ordering and authorization rules. No friction entries required triage. Deploy the server before using the new requests in the separate interface.


## Context and Orientation

Hanmoto is a Haskell service that stores versioned HTML publications. `hanmoto-api` holds the HTTP route types and generates the OpenAPI document, `hanmoto-core` holds the PostgreSQL queries, `hanmoto-server` holds the handlers, and `hanmoto-client` holds the typed client and the CLI. The interface is a separate project that consumes `docs/openapi.json`.

**Routes.** `hanmoto-api/src/Hanmoto/Collection/Api.hs` declares `CollectionsRoutes`, a Servant record (one field per route) with three fields. `list` pages summaries, `suggestions` returns ranked names and `collection` captures the next path segment as an identifier. `Credentials` adds the authorization headers. `Paged` is a response in the Relay envelope, `{"edges":[{"node":…,"cursor":…}],"pageInfo":{…}}`. `Reply` is a plain JSON success or a *problem document*, an `application/problem+json` error whose `code` comes from `hanmoto-api/src/Hanmoto/Api/Result.hs`. A `Lenient` query parameter reaches the handler even when it fails to parse, so authentication happens before the 400.

**Handler.** `collectionServer` in `hanmoto-server/src/Hanmoto/Collection/Handler.hs` implements the listing and suggestions. It verifies the caller, turns `relation` into a permission (`any` is `View`, `owned` is `Own`, `managed` is `Manage`, `editable` is `Contribute`), and asks `env.authority.lookupCollections` for the identifiers on which the caller holds it. That call goes to En, the authorization service (mori://shinzui/en). `route` wraps a `Reply` handler, `routePage` wraps a `Paged` one, `db` runs a query, and `failed spec detail` builds a problem.

**Query.** `listCollections` in `hanmoto-core/src/Hanmoto/Collection/Store.hs` restricts the shared `base` select to those identifiers, applies the title filter, and passes a `SortSpec` to `paginate` from mori://shinzui/relay-pagination. This is *keyset paging*: a cursor stores the last row's sort values and the next page starts after them. `paginate` wraps the select as a subquery, so a sort column must be a named output of `base`, and the row type must expose the same value. Each cursor carries a fingerprint of its sort columns, so a cursor from another sort is already rejected as `invalid_cursor`.

**Tests.** `hanmoto-server/test/PaginationTest.hs` seeds 45 collections across three titles with one update time, and checks full walks with `testConformance`. `hanmoto-server/test/ManagementTest.hs` runs HTTP scenarios against an in-memory authority; its collection scenario starts where `board` is generated. `hanmoto-api/test/OpenApiTest.hs` checks every operation identifier, served path and schema. `tests/api/collections.hurl` and `tests/api/perimeter.hurl` run against a real server.

**Relevant decisions.** [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) requires listings to intersect En's identifiers with PostgreSQL before paging, and states the update-time order that M1 adds to. [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) requires a visibility check before a collection title is read. [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) sets the problem-document format. The ADR directory follows a plain file convention and has no OKF profile.


## Plan of Work

### Milestone 1: sort the listing by title

This milestone lets a caller walk every visible collection from A to Z.

In `hanmoto-api/src/Hanmoto/Collection/Api.hs` add `CollectionSort` with the wire values `updated` and `title`, following `PublicationRelationFilter` for its `ToHttpApiData` and `FromHttpApiData` instances. Add it to `list` as an optional lenient query parameter `sort`, after `q`. In `hanmoto-api/src/Hanmoto/Api/OpenApi.hs` give it a `ToParamSchema` instance through `filterSchema`.

In `hanmoto-core/src/Hanmoto/Collection/Store.hs` add one output to `base`, `left(lower(btrim(c.title)),100) AS title_key`, and a matching `titleKey` field on `CollectionRow`. Give `listCollections` an order argument. Update order keeps its current `SortSpec` exactly, so cursors already held by clients stay valid. Title order uses `title_key` ascending, then `collection_id` ascending.

In the handler, parse `sort` with `parseFilter "sort"` beside the other filters, defaulting to `updated`. An unknown value then returns the listing's usual 400 `invalid_filter` with `parameter` set to `sort`. Pass `Nothing` at the existing call sites in `hanmoto-client/app/Main.hs` and the two test files.

For the proof, vary the seeded collection titles in `PaginationTest.hs` among "Board", "archive" and "Cabinet", which gives mixed case and many ties. Add a conformance walk that expects order by lowercased title and then identifier. Add a check that a title-order cursor sent without `sort` returns 400 `invalid_cursor`. In `ManagementTest.hs` check that `sort=bogus` returns `invalid_filter`.

### Milestone 2: suggest names

This milestone adds the autocomplete request.

Add the route field `suggestions` to `CollectionsRoutes`, **between** `list` and `collection`. Servant tries fields in order, and the capture would otherwise treat the word `suggestions` as an identifier and answer 400 `collection_id`. The route takes optional lenient `q`, `relation` and `limit`, and replies with `CollectionSuggestions`. Register the operation identifier `suggestCollections` in `OpenApi.hs` and describe `q` and the accepted `limit` range and default in the generated contract.

Add `suggestCollections` to the store module. It selects identifier, title and owner from active collections in the visible set. With text, it keeps titles that contain it, ignoring case, and orders them by rank, then lowercased title, then identifier. Without text, it orders by update time descending, then identifier. Reuse the wildcard escaping in `listCollections` by lifting `escape` and the identifier filter to module level, so `%`, `_` and `\` match literally. The ranked order is:

```sql
ORDER BY CASE WHEN btrim(c.title) ILIKE $prefix ESCAPE E'\\' THEN 0
              WHEN btrim(c.title) ILIKE $word   ESCAPE E'\\' THEN 1
              ELSE 2 END,
         lower(btrim(c.title)), c.collection_id
```

Here `$prefix` is the escaped text followed by `%`, and `$word` is `% ` followed by `$prefix`.

The handler verifies the caller, validates the parameters, looks up the visible identifiers with the same relation mapping as the listing (share it in one function), and requests `limit + 1` rows. It returns the first `limit` and sets `hasMore` when the extra row exists. Trim `q` first and treat an empty result as missing. Validation failures are problem documents:

| Input | Response |
| --- | --- |
| `limit` that is not a whole number from 1 to 20 (default 10) | 400 `page_limit` |
| `relation` outside the four known values | 400 `bad_request` |
| `q` over 200 characters or containing a null character | 400 `bad_request` |

Extend the collection scenario in `ManagementTest.hs`. Create collections titled "Board reviews", "Annual board pack", "Keyboard research" and "100% done". Cover the rank order, case, a literal `%`, a blank query, `limit=1` with `hasMore`, each 400, and a deleted collection being absent. Check visibility with two callers: someone with no role gets an empty list, and a viewer gets a collection under `relation=any` but not under `relation=editable`. Finally check that `GET /v1/collections/suggestions` without credentials is 401. In `OpenApiTest.hs` add the path to `servedPaths` and validate both new schemas. Do not add the operation to `pageOperations`.

### Milestone 3: verify on a server and document

Add an unauthenticated request for the new route to `tests/api/perimeter.hurl`, expecting 401. In `tests/api/collections.hurl`, before the deletion, add `sort=title` and a suggestion request for the fixture's title that expects its identifier.

In `docs/user/build-a-management-interface.md`, extend "Build collection screens" with the A–Z request and the picker. Tell interface authors to wait about 200 ms after the last keystroke, discard responses that no longer match the input, use `relation=editable` when choosing a destination, and submit the identifier because titles are not unique. In `docs/user/publication-api.md`, document the parameters, order and errors under "Collections". Add the route to `docs/capabilities/share-roles-through-collections.md`, and an entry to each bundle's `log.md`.

Amend [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) to record the title order and that suggestions are ranked, bounded and unpaged over the same En-authorized set.


## Concrete Steps

Run everything from the repository root inside `nix develop`. After M1, and again after M2:

```bash
cabal build all
just management-test
cabal test hanmoto-server:hanmoto-server-pagination
cabal test hanmoto-api:hanmoto-api-openapi
just openapi
just openapi-check
```

Each suite reports `PASS`, and `openapi-check` prints no difference. `just openapi` rewrites `docs/openapi.json`; its diff should contain only the additions named here.

For M3, use the local provider builds described in [Operate standalone](../user/operate-standalone.md). In the terminal running `just interface-test`, export `SHOMEI_SERVER` and `SHOMEI_ADMIN` as the absolute paths from `cabal list-bin exe:shomei-server` and `cabal list-bin exe:shomei-admin` in mori://shinzui/shomei. Set `EN_SERVER` and `EN_MIGRATE` the same way for `exe:en-server` and `exe:en-migrate` in mori://shinzui/en.

Start a disposable server in one terminal and run the checks from another.

```bash
just api-perimeter-server 18080
```

```bash
just api-validate
just api-perimeter 18080
just interface-test
just docs-check
nix fmt
```

The perimeter server has no real sign-in, so it only proves the 401 responses. `just interface-test` starts real identity and authorization providers and runs the `collections` recipe with a real token. It needs those providers' local checkouts and downloads a browser. If it cannot run, record that in Progress and leave M3 open.

Commit at each milestone with a Conventional Commits subject and these trailers:

```text
ExecPlan: docs/plans/40-sort-the-collection-listing-by-title-and-suggest-collection-names-for-the-interface.md
Intention: intention_01maqd66rxey8sbvznyq2qkcwn
```


## Validation and Acceptance

The plan is complete when all of these hold:

1. Following `endCursor` through `GET /v1/collections?sort=title&first=20` returns each visible collection exactly once in title order, ignoring case. Walking backward returns the same sequence.
2. `GET /v1/collections` without `sort` returns the same order as before.
3. With the four fixture titles, `q=boa` returns "Board reviews", "Annual board pack" and "Keyboard research" in that order, and `q=100%` returns only "100% done".
4. A caller with no role on a collection never receives its name from either route. An administrator receives every active one.
5. A viewer does not see a collection under `relation=editable`, so the picker offers only destinations the caller may contribute to.
6. The Hurl checks and `just openapi-check` pass.


## Idempotence and Recovery

Every change is additive and read-only at run time. There is no migration, so rolling back means deploying the previous server. All commands can be repeated; the tests use disposable databases. The `collections` Hurl recipe creates and deletes its own collection and needs a fresh `col_` identifier on each run, which `just interface-test` supplies.

Deploy the server before an interface that uses the new requests. An older server ignores `sort` and returns update order, and it answers the suggestions path with 400 `collection_id`.


## Interfaces and Dependencies

No new library is needed. In `hanmoto-api/src/Hanmoto/Collection/Api.hs`:

```haskell
data CollectionSort = SortUpdated | SortTitle -- "updated", "title"

data CollectionSuggestion = CollectionSuggestion
  {collection :: !Text, title :: !Text, owner :: !Text}

data CollectionSuggestions = CollectionSuggestions
  {suggestions :: ![CollectionSuggestion], hasMore :: !Bool}

suggestions :: mode :- "suggestions" :> Credentials
  ( QueryParam' '[Optional, Lenient] "q" Text
      :> QueryParam' '[Optional, Lenient] "relation" PublicationRelationFilter
      :> QueryParam' '[Optional, Lenient] "limit" Int
      :> Reply 'GET "Collection names matching the text" CollectionSuggestions )
```

In `hanmoto-core/src/Hanmoto/Collection/Store.hs`:

```haskell
data CollectionOrder = ByUpdated | ByTitle

data SuggestionRow = SuggestionRow {collection :: !Text, title :: !Text, owner :: !Text}

listCollections :: (Store :> es) => CollectionOrder -> CollectionFilter -> PageRequest -> Either CursorError (Eff es (Connection CollectionRow))

suggestCollections :: (Store :> es) => Set CollectionId -> Maybe Text -> Int64 -> Eff es [SuggestionRow]
```

The interface (mori://shinzui/hanmoto-ui) and its generated client (mori://shinzui/hanmoto-ts-client) consume `docs/openapi.json`. Updating them is outside this plan.

Revision (2026-12-25). Clarified how to supply the provider binaries and how the generator publishes the validated suggestion limits for interface clients.
