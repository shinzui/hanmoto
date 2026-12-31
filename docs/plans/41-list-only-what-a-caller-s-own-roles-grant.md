---
id: 41
slug: list-only-what-a-caller-s-own-roles-grant
title: "List only what a caller's own roles grant"
kind: exec-plan
created_at: 2026-12-31T16:24:32Z
intention: "intention_01mb6eksc0efa8am5hwnnt6jr5"
provenance:
  created_by:
    model: "claude-opus-5-6"
    harness: "claude-code"
    at: 2026-12-31T16:24:32Z
  reviews:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-31T16:32:33Z
      verdict: "changes-requested"
      note: "Publication lookup in the fixture omits admin inheritance. Correct suggestion errors and specify reproducible En, paging and CLI checks."
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-31T16:36:18Z
      verdict: "approved"
      note: "Rechecked the revised plan against the schema, handlers and fixtures. Verified both management modes, standalone tests, CLI help, OpenAPI and docs on the baseline."
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-31T16:32:33Z
      mode: "update"
      note: "Align fixture and route contracts, cover grants and revocation, and give repeatable validation steps for both management modes."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-31T17:46:58Z
      mode: "implement"
      note: "Implemented and verified the granted listing filter and its contract."
---

# List only what a caller's own roles grant

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

By default, a deployment administrator sees every active publication in Hanmoto. The reader page needs to distinguish publications someone shared with that person from those they can open solely because they administer the deployment.

With `relation=granted`, the publication list, collection list and collection suggestions include only items the caller can view through ordinary roles. A role can belong to the caller or to a team they belong to. A collection role also covers its member publications. Share links and deployment administration alone do not qualify. For a caller without administrator access, `granted` and `any` return the same results.

Try it as an administrator with no ordinary roles. `GET /v1/publications` lists active publications and `GET /v1/publications?relation=granted` returns an empty page. Give that administrator Viewer on one active publication and the second request returns exactly that publication.


## Progress

- [x] M1 (2026-12-31). All three routes distinguish ordinary roles from administrator access. `cabal build all`, the in-process management and CLI tests, the 20 pagination tests, the association and OpenAPI suites, and `just openapi-check` passed. The generated contract gained exactly three `granted` enum values.
- [x] M2 (2026-12-31). The disposable En adapter suite confirmed the publication and collection grants and revocation. `just share-test` passed the standalone HTTP journey. Both CLI list help screens showed `granted`, and `just cli-help-test`, `just docs-check`, `nix fmt` and `git diff --check` passed.


## Surprises & Discoveries

- 2026-12-31. In `hanmoto-server/test/ManagementTest.hs`, publication `lookup` currently calls `hasRole`, bypassing administrator inheritance even for `View` and `Manage`. Collection lookup already uses `effectiveCollection`. Without fixing this difference, an empty administrator page could pass for the wrong reason.
- 2026-12-31. In `hanmoto-server/src/Hanmoto/Collection/Handler.hs`, the paged list uses `parseFilter` and suggestions use `suggestionParam`. They return different errors for the same invalid relation.
- 2026-12-31. The disposable stack reads `HANMOTO_SERVER` as a binary path. The CLI reads the same variable as a deployment name. Exporting the path across test runs caused `CliAcceptance.hs` to fail with “invariant selected-target failed”. Scope that path to the stack command.
- 2026-12-31. A fresh `nix develop` spent several minutes fetching dependencies. The checks ran with the terminal's existing Nix-provided GHC 9.12.4, Cabal and PostgreSQL toolchain. See FRIC-33 in `docs/friction-log/`.


## Decision Log

- Decision: Add a value to the existing `relation` filter instead of a new query parameter or route.
  Rationale: `relation` already selects which En permission the listing looks up. A new value composes with `status`, `q`, `collection`, sorting and paging without new rules.
  Date: 2026-12-31

- Decision: Name the value `granted`.
  Rationale: `direct` is the schema's word (`direct_view`), but in the guides "direct" means a role on the publication itself, as opposed to one from its collection. This filter includes both.
  Date: 2026-12-31

- Decision: Leave `relation=any` and its default unchanged.
  Rationale: The CLI, the console's management pages and other clients rely on administrators seeing everything through it.
  Date: 2026-12-31

- Decision: Accept `granted` on collection suggestions too.
  Rationale: All three routes share one filter type. Refusing the value on one of them would need a second type for no benefit.
  Date: 2026-12-31


## Outcomes & Retrospective

The three listings now filter on ordinary person and team grants before
ordering or paging. Publication results include access through collection
roles and still require management authority for archived rows. The default
catalog includes administrator visibility, and the new option is available
through both CLI list commands and the generated OpenAPI contract. ADR 010
records the use of En's existing `direct_view` permission for the filter.

FRIC-33 in `docs/friction-log/` was accepted after the checks passed with
the existing Nix-provided toolchain.


## Context and Orientation

Hanmoto is a Haskell service that stores and serves versioned HTML publications. Hanmoto asks the authorization service En which objects a caller can access. An En lookup returns the IDs of all objects on which a caller has a given permission. Hanmoto intersects those IDs with its PostgreSQL catalog and pages the result.

The schema is `config/publication.en`. For both `publication` and `collection` it defines `can_view = direct_view | policy->can_administer`. `direct_view` covers the owner, manager, editor, commenter and viewer relations, each of which may name a team's members, and for a publication also `collection->direct_view`. Both lookups work with the existing schema.

The filter type is `PublicationRelationFilter` in `hanmoto-api/src/Hanmoto/Api/Publication.hs`, with constructors `AnyRelation | Owned | Managed | Editable`. Its `ToHttpApiData` and `FromHttpApiData` instances convert filter values to and from URL text. `hanmoto-api/src/Hanmoto/Api/OpenApi.hs` builds the schema's enum from `[minBound .. maxBound]`, so a new constructor appears there by itself. `hanmoto-api/src/Hanmoto/Collection/Api.hs` uses the same type for the collection listing and suggestions.

Two functions turn the filter into a permission. `listPublications` in `hanmoto-server/src/Hanmoto/Server/Management.hs` uses `Auth.View`, `Auth.Own`, `Auth.Manage` and `Auth.Publish`. `visibleCollections` in `hanmoto-server/src/Hanmoto/Collection/Handler.hs` does the same with `Auth.Contribute` for `Editable`. `Permission` is declared in `hanmoto-server/src/Hanmoto/Server/Authority.hs`, and `permissionName` in `hanmoto-server/src/Hanmoto/Server/En.hs` gives each one its En name. The `owned` filter already excludes administrator inheritance by mapping `Own` to `direct_erase`.

The in-process management test in `hanmoto-server/test/ManagementTest.hs` uses a temporary PostgreSQL database and a substitute for En that stores roles in memory. It also runs `exerciseCli` in `hanmoto-server/test/CliAcceptance.hs`. Setting `HANMOTO_TEST_EN_URL` replaces that whole run with an adapter test from `hanmoto-server/test/EnAcceptance.hs`. Run both modes separately.

The CLI (`hanmoto-client/app/Main.hs`) uses the shared parser for `hanmoto list` and `hanmoto collection list`. Both commands collect pages into a JSON array.

Three architecture decision records (ADRs) guide this change. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) introduces administrator inheritance and keeps the `direct_*` permissions as the separate basis for ordinary roles. [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) defines listings as a catalog intersected with En lookup, filtered before paging. [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) puts collection roles inside the direct permissions. A cursor identifies where to resume in the sorted results. Applying the filter before taking a page keeps unrelated rows from affecting the page or its cursors.

The downstream reader page is planned in `mori://shinzui/hanmoto-ui/plans/15-give-readers-a-library-of-every-publication-and-collection-they-can-access`. That plan owns the client refresh after the server contract lands.


## Plan of Work

### Milestone 1. Filter the three listings and publish the contract

Add `Granted` last in `PublicationRelationFilter`. Encode and parse `granted` and include it in the parse error. In `Authority.hs`, add `ViewGranted` to `Permission` and document it as a listing permission for both object types. In `En.hs`, add the branch shown under Interfaces and Dependencies to `permissionName`. Select `Auth.ViewGranted` for `Granted` in `listPublications` and `visibleCollections`. Keep all existing branches, including the default `AnyRelation`, unchanged.

Only the initial lookup changes. Preserve proof checks and the separate `Auth.View` check in `visibleTitles` for a collection's title. Keep the archived publication intersection with `Auth.Manage`. An administrator with Viewer qualifies for an archived row because they can also manage it. An ordinary Viewer cannot see that archived row. Leave detail, view grants and audit attribution alone.

In `ManagementTest.hs`, change publication `lookup` to filter the same keys with `effectiveRole`. Keep `holdsDirectly` and `holdsDirectlyOn` based on ordinary roles. In `granted`, give `ViewGranted` the five roles accepted by `View`. Keep it out of both administrator permission lists. In `hanmoto-server/test/AssociationFixture.hs`, add the same publication case in `decide` before its catch-all. That fixture has no collection support.

Exercise the HTTP routes using the existing clients and fresh objects created by `owner`. Scope assertions by unique titles or IDs so earlier data cannot affect the result. Seed the administrator as `Auth.PersonSubject "administrator"` in `roles` or `collectionRoles` as appropriate. The fixture's `resolveSubject` does not recognize that name. Remove each temporary grant before the next case.

- Start with two active publications in one collection. For the administrator, omitted relation and `any` include both publications and the collection. With `granted`, both pages are empty. Give the administrator Viewer on just one publication. Only that row appears, even with `q` and `collection` together, and the collection list stays empty. Replace that grant with Viewer on the collection and expect both rows and the collection. Revoke it and expect empty results again.
- Use the fixture's `member`, who belongs to `team`, and `Auth.TeamMembers "team"` to check direct and team roles, including a team role on a collection. Compare ordered IDs from `granted` and `any` against known matches. For `status=archived`, check administrator access with and without Viewer and compare a non-administrator Viewer with a Manager.
- For suggestions, reuse the existing `boa` query with `limit=1`. The administrator starts with no suggestions and `hasMore=false` under `granted`. Give Viewer on “Annual board pack” alone and expect that result with `hasMore=false`, even though “Board reviews” ranks higher under `any`. Grant both and expect “Board reviews” with `hasMore=true`. Remove both grants before the existing rename. This proves filtering happens before the limit.
- Send `relation=bogus` as an authenticated caller to all three routes. Check the distinct errors under Validation and Acceptance.

In `hanmoto-server/test/PaginationTest.hs`, have the fixture return a known subset of the 45 IDs for each `ViewGranted` lookup, for example every other ID. Add `testConformance` walks with a small page size for publications with a title query and collections with `sort=title`. Compare both directions to the independently filtered and sorted fixture rows, including ties. Leave the existing default walks intact.

In `CliAcceptance.hs`, use `successAs` and `present` to run both list commands with `--relation granted`. Check that the member's own publication and collection appear. For the administrator, show the same objects appear by default and disappear with the flag. This catches a CLI that accepts the option but drops it.

In `hanmoto-api/test/OpenApiTest.hs`, check the `relation` query enum for each GET operation. Regenerate `docs/openapi.json` and verify the only changes are three appended `"granted"` values. M1 passes when the local suites and contract checks below confirm these results.


### Milestone 2. Verify real providers and document the filter

In `EnAcceptance.hs`, extend `exerciseEn` after linking policies. The administrator's `View` lookup returns all 101 publications and `ViewGranted` returns none. Check that `reader` gets the 100 direct grants, then all 101 after the existing team grant. In `exerciseCollections`, while the shelf link exists, check both `lookupCollections` and publication `lookup` for `shelf-viewer` and `shelf-team-member`. Each gets the shelf and its page. Give the administrator Viewer on that shelf, verify exactly that shelf and page, then remove the role. Both granted sets must become empty while `View` still includes those objects. Preserve the existing unlink and bulk tests.

In `tests/acceptance/standalone-management.py`, beside `administrator_owned` after policy reconciliation, compare ordered publication IDs from the real HTTP responses. The administrator sees all three by default and none with `granted`. The person gets the same three in both requests.

Document `granted` for personal reading lists and `any` for all visible items in the catalog and collection walkthrough in `docs/user/build-a-management-interface.md`. Cover both collections and suggestions in `docs/user/publication-api.md`, and update `docs/user/publish-and-revise.md`, `hanmoto-client/help/publish.md` and both `--relation` help strings in `hanmoto-client/app/Main.hs`. Set a current UTC `timestamp` in all three guides, adding it where absent. Record the change once in `docs/user/log.md`. Add a sentence to ADR 010 explaining that `relation=granted` looks up `direct_view` to exclude administrator inheritance. Verify the provider results, help and docs with the M2 commands.


## Concrete Steps

Work from the repository root inside `nix develop`. For M1, run the in-process suite with the En endpoint unset so it exercises the handlers and CLI.

```bash
cabal build all
env -u HANMOTO_TEST_EN_URL -u HANMOTO_SERVER just management-test
cabal test hanmoto-server:hanmoto-server-pagination hanmoto-server:hanmoto-server-association hanmoto-api:hanmoto-api-openapi
just openapi
just openapi-check
git diff -- docs/openapi.json
```

Each suite reports `PASS`. The management run names “management authorizes, publishes, and returns authority-filtered history”. The contract check shows no difference from the regenerated file. Inspect the Git diff for the three enum additions.

For M2, use local provider binaries from `mori://shinzui/en` and `mori://shinzui/shomei`. If the four provider variables already point to built executables, skip this block. Otherwise use the registered checkouts in the same shell.

```bash
en_dir="$(mori path shinzui/en)"
shomei_dir="$(mori path shinzui/shomei)"
(cd "$en_dir" && cabal build exe:en-server exe:en-migrate)
(cd "$shomei_dir" && cabal build exe:shomei-server exe:shomei-admin)
export EN_SERVER="$(cd "$en_dir" && cabal list-bin exe:en-server)"
export EN_MIGRATE="$(cd "$en_dir" && cabal list-bin exe:en-migrate)"
export SHOMEI_SERVER="$(cd "$shomei_dir" && cabal list-bin exe:shomei-server)"
export SHOMEI_ADMIN="$(cd "$shomei_dir" && cabal list-bin exe:shomei-admin)"
```

Use `tests/acceptance/standalone_stack.py` to start fresh services with `config/publication.en`, wait for readiness and remove the temporary database on exit. The adapter test writes relationships for fixed names and compares exact sets. Never point it at a shared En.

```bash
cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-migrate
HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)" \
HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)" \
HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)" \
PYTHONPATH=tests/acceptance python3 -B - <<'PY'
from contextlib import ExitStack
from pathlib import Path
from tempfile import TemporaryDirectory
import os, subprocess
from standalone_stack import origin, start_stack

with TemporaryDirectory() as work, ExitStack() as stack:
    services = start_stack(stack, Path(work))
    env = dict(os.environ, HANMOTO_TEST_EN_URL=origin(services.en_port),
               HANMOTO_TEST_EN_KEY=services.en_key)
    env.pop("HANMOTO_TEST_EN_PREVIOUS_SCHEMA", None)
    subprocess.run(["just", "management-test"], env=env, check=True)
PY
```

Expect “standalone authority against En” and `PASS`. The next command creates a separate stack for the full HTTP journey. Run the log command once after editing the guides, using the UTC date of their timestamps.

```bash
just share-test
okf log add docs/user --date "$(date -u +%F)" -m "Describe relation=granted for personal publication and collection lists and suggestions."
just cli-help-test
"$(cabal list-bin exe:hanmoto)" list --help
"$(cabal list-bin exe:hanmoto)" collection list --help
just docs-check
nix fmt
git diff --check
```

Expect “Standalone management, delegation, authorization, and signed reads passed.” Both help screens list `granted` and both documentation bundles validate. Review the formatting diff and rerun affected checks if formatting changes any tested inputs. If providers are unavailable, still run the independent checks, record the blocker in Progress and leave M2 open.

Commit each milestone with a Conventional Commits subject and include both trailers.

```text
ExecPlan: docs/plans/41-list-only-what-a-caller-s-own-roles-grant.md
Intention: intention_01mb6eksc0efa8am5hwnnt6jr5
```


## Validation and Acceptance

M1 requires passing local checks and the following observable behavior.

1. On `GET /v1/publications` and `GET /v1/collections`, omitted relation and `any` retain administrator visibility. With `granted`, an administrator sees only ordinary grants, including collection membership in the publication list. Removing the last grant removes the row. Archived publications still require management access.
2. Non-administrators get the same ordered results for `granted` and `any`, including team and collection roles. Search, collection filtering and forward and backward paging produce the expected IDs without gaps or duplicates.
3. `GET /v1/collections/suggestions?relation=granted` ranks and limits only granted collections. With no grants, `suggestions` is empty and `hasMore` is false.
4. `relation=bogus` returns HTTP 400 on all three routes. Both paged lists return `invalid_filter` with `parameter=relation`. Suggestions return `bad_request`.
5. Both CLI listings honor `--relation granted`. The three OpenAPI enums read `any, owned, managed, editable, granted` in order.

M2 requires the real En and standalone comparisons in Milestone 2 to pass, including the administrator losing the granted rows after revocation. The guides, CLI help and ADR 010 must agree with the behavior above, and the help and documentation checks must pass.


## Idempotence and Recovery

There is no database migration or En schema change. Regenerate the contract with `just openapi` after correcting the source. Repeat the adapter block from the beginning for a fresh database. Check `docs/user/log.md` before repeating the log command to avoid a duplicate entry.

Deploy the server before clients send `granted`. If rolling back, first stop clients sending the value or roll them back. Older servers reject it with the route-specific 400 errors above. Never retry a personal reading list with `any`, which can silently broaden the results for administrators.


## Interfaces and Dependencies

No new library is needed. Extend the existing declaration in `hanmoto-api/src/Hanmoto/Api/Publication.hs` and keep its deriving clause.

```haskell
data PublicationRelationFilter = AnyRelation | Owned | Managed | Editable | Granted
```

Map the new `Permission` constructor in the `permissionName` case expression in `hanmoto-server/src/Hanmoto/Server/En.hs`.

```haskell
ViewGranted -> "direct_view"
```

`docs/openapi.json` is the contract for `mori://shinzui/hanmoto-ts-client` and `mori://shinzui/hanmoto-ui`. The console plan covers both client updates.

Revision note (2026-12-31). Corrected the instructions for administrator lookup and route-specific errors, made the paging, suggestion and CLI checks observable, and replaced the En placeholders with a disposable test run so both management modes can be verified independently.
