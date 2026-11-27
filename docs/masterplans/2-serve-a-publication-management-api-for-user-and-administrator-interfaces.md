---
id: 2
slug: serve-a-publication-management-api-for-user-and-administrator-interfaces
title: "Serve a publication management API for user and administrator interfaces"
kind: master-plan
created_at: 2026-11-27T08:34:02Z
intention: "intention_01m8e23er9ede98bn24rhqtb3b"
provenance:
  created_by:
    model: "claude-opus-5-5"
    harness: "claude-code"
    at: 2026-11-27T08:34:02Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-27T14:01:53Z
      mode: "implement"
      note: "Coordinate implementation and acceptance of the management API"
---

# Serve a publication management API for user and administrator interfaces

This MasterPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.


## Vision & Scope

After this initiative, a browser UI can be built against Hanmoto's management API without any private knowledge of the server. A signed-in person opens the UI and sees a page of the publications they can reach. The page is sorted by most recent change and can be filtered by lifecycle state, by the caller's relationship ("owned by me", "I can manage", "I can edit") and by title. Opening a publication shows its details, the actions the caller may take, its revision history, labels, collaborators, share links and an activity feed. From the same screen the person can publish a new revision by uploading files, roll back, label, withdraw, archive, restore, share, revoke, change roles, transfer ownership and erase, according to their role. A deployment administrator uses the same API to see every publication in the deployment, including archived publications and erased tombstones. An administrator can open any revision's content and repair ownership, roles and share links. Every administrative act appears in the publication's activity as an administrative act.

The API follows the haskell-jitsurei API standards: mori://shinzui/haskell-jitsurei/docs/api-overview, mori://shinzui/haskell-jitsurei/docs/api-servant-routes, mori://shinzui/haskell-jitsurei/docs/api-rfc9457-problem-details, mori://shinzui/haskell-jitsurei/docs/api-openapi-from-types, mori://shinzui/haskell-jitsurei/docs/api-relay-pagination and mori://shinzui/haskell-jitsurei/docs/api-hurl-integration-testing. Routes are `NamedRoutes` records whose operations are `MultiVerb`s, management failure responses use `application/problem+json` and every unbounded list is a Relay connection. The Relay 400 response uses the pagination library's JSON schema. The OpenAPI 3.1 document is derived from the route types and pinned by conformance tests. Each resource family has a Hurl suite that runs against the live server. A browser on a configured origin can call the API because the server answers CORS preflight requests for that origin.

Included: contract conformance for the existing management routes, CORS, Relay-paginated publication and revision listings over a PostgreSQL catalog, a caller session and capabilities read, listings of collaborators, share links and labels, a publication activity feed, a deployment administrator role decided by En, administrator listings and audit, a developer guide for UI authors, and proof of the user and administrator workflows on a real Shomei and En stack.

Excluded: the UI itself; browser sign-in (Shomei owns the OAuth or OIDC flow and the UI presents the resulting bearer token); display names and avatars for principals (a directory concern for Shomei or, in Kikan, Meibo); full-text search inside page content; an API for granting or revoking administrators (operators write that En relationship, and the API only lists it); Kikan-En adoption of the administrator relation, which is follow-up work against mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6; and bucket CORS for direct signed uploads from a browser, unless EP-14 finds the platform already provides it. Browsers upload through the proxied upload route.


## Decomposition Strategy

The initiative splits by the behavior a UI author relies on, not by package. Each concern still lands in the six-package Keiro layout (`hanmoto-api`, `hanmoto-core`, `hanmoto-server`, `hanmoto-client`, `hanmoto-workers`, `hanmoto-migrations`), and the module paths stay domain-first as `Hanmoto/<Aggregate>/<Layer>.hs`.

EP-9 brings what exists up to the standards before anything is added. A UI decodes one error dialect and needs CORS, and later routes inherit the shared response tail, the problem catalog, the OpenAPI conformance tests and the Hurl workspace. Building new routes first would copy the existing gaps. Those gaps are a missing 500 arm, plain-text servant rejections, `show` output leaking into a 409 `detail`, no security scheme, no stable `operationId`s, a one-line unsorted artifact and no CORS.

EP-10 owns the publication catalog and Relay pagination. Listing is the first screen of any UI, and the current `after`/`limit` route sorts by publication ID, which the standard forbids. The catalog table, the Relay plumbing and the session read are one concern. All three answer "what can I see and what may I do", and the first paginated endpoint needs to prove the plumbing that later lists reuse.

EP-11 and EP-12 are separate because their storage questions are independent. EP-11 lists collaborators, share links and labels from sources that already exist: En relationships for roles, `hanmoto.share_links` for links and `hanmoto.label_names` with the projection for labels. EP-12 adds a new erasable projection of publication activity that is written in the same transactions as the facts it describes. Combining them would make one plan carry both a pass-through to En and a new transactional write path.

EP-13 adds the administrator role. It changes the En schema, which is a durable authorization boundary under [ADR 005](../adr/005-gate-management-on-publication-authority.md). It depends on the catalog (EP-10) for deployment-wide listings and on activity (EP-12) for audit. Its first milestone, proving that En lookup and check follow the new arrow, carries no dependency and can run early.

EP-14 is the acceptance and documentation stream. It is not a second implementation of the earlier work. It writes the UI developer guide and runs the user and administrator journeys as Hurl workflows against a disposable standalone stack with real Shomei and En. It also sets the deployment's allowed UI origins. MasterPlan 1 used EP-7 for its live acceptance in the same way.

Alternatives considered: one plan per resource family (rejected because the error contract and Relay plumbing would be re-solved in each plan), an `/v1/admin` mirror of every per-publication route (rejected because the En arrow already lets the existing routes serve administrators, so only deployment-wide reads need admin routes), and a Hanmoto-side "is admin" bypass of En (rejected under ADR 005, which makes En the only decision point).

Relevant local ADRs: [ADR 001](../adr/001-compose-one-postgresql-migration-plan.md) (application tables live in the `hanmoto` schema and join the one composed migration plan, which affects EP-10, EP-11 and EP-12), [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) (projection rows, erasable metadata and receipts commit with the event, and erasure removes descriptive rows, which governs the EP-10 catalog and EP-12 activity), [ADR 005](../adr/005-gate-management-on-publication-authority.md) (En decides every permission, and listings use En lookup, which affects EP-10, EP-11 and EP-13), [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) (view grants for administrators), [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) (share facts feed EP-11 listings and EP-12 activity) and [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) (signed uploads, relevant to EP-14's browser upload decision). ADRs 002 and 004 do not bear on this initiative. The portfolio decisions cited by [MasterPlan 1](1-bootstrap-the-hanmoto-publication-service.md) still apply: mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-1, mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-4 and mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-5.


## Exec-Plan Registry

| # | Title | Path | Hard Deps | Soft Deps | Status |
|---|-------|------|-----------|-----------|--------|
| 9 | Conform the management API to the fleet HTTP standards | [docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md](../plans/9-conform-the-management-api-to-the-fleet-http-standards.md) | None | None | Complete |
| 10 | Catalog publications with Relay pagination and caller capabilities | [docs/plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md](../plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) | EP-9 M1, EP-13 M1 | EP-9 | Complete |
| 11 | List collaborators, share links and labels | [docs/plans/11-list-collaborators-share-links-and-labels.md](../plans/11-list-collaborators-share-links-and-labels.md) | EP-10 M1 | EP-10 | Complete |
| 12 | Record and serve publication activity | [docs/plans/12-record-and-serve-publication-activity.md](../plans/12-record-and-serve-publication-activity.md) | EP-10 M1 | EP-11 | Complete |
| 13 | Administer every publication through an inherited En policy | [docs/plans/13-administer-every-publication-through-an-inherited-en-policy.md](../plans/13-administer-every-publication-through-an-inherited-en-policy.md) | M1: none. M2: EP-10. M3: EP-12 | EP-11 | Complete |
| 14 | Publish the interface developer guide and prove user and administrator workflows | [docs/plans/14-publish-the-interface-developer-guide-and-prove-user-and-administrator-workflows.md](../plans/14-publish-the-interface-developer-guide-and-prove-user-and-administrator-workflows.md) | EP-9, EP-10, EP-11, EP-12, EP-13 | None | Complete |

Status values: Not Started, In Progress, Complete, Cancelled.
Hard Deps and Soft Deps reference other rows by their # prefix (e.g., EP-1, EP-3).
A whole-child hard dependency requires that child to be Complete. If only a milestone's
accepted output is needed, name it explicitly (e.g., EP-1 M1) and explain it below.


## Dependency Graph

EP-9 M1 is the root. It delivers the shared error contract in `hanmoto-api/src/Hanmoto/Api/Result.hs`: an `InternalFault` 500 arm on `Outcome` and `Responses` (named so it cannot clash with `ShareAudience`'s `Internal` constructor), the problem catalog, and servant `ErrorFormatters` that render problem documents. Every new route in EP-10 through EP-13 uses that tail, so starting them earlier would mean editing their response unions twice. EP-9 M2 (OpenAPI conformance tests, security scheme and `operationId`s) and EP-9 M3 (CORS and the Hurl workspace) are soft prerequisites for EP-10. EP-10 can begin after M1 and pick up the tests when they land.

EP-10 M1 introduces the Relay plumbing, which is the `relay-pagination` package cohort, the `Hanmoto.Api.Page` module and the conformance harness. It proves that plumbing on the publication listing over the new catalog table. EP-11 and EP-12 paginate with that plumbing, so each needs EP-10 M1 accepted. After that EP-11 and EP-12 proceed in parallel. They share no tables. EP-12 activity covers share and role changes, but it reads them at the points where `hanmoto-server/src/Hanmoto/Server/ShareStore.hs` and `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs` already commit, not through EP-11's read routes. That is why EP-11 is only a soft dependency.

EP-13 M1 changes `config/publication.en`, writes the policy link for new and existing publications, and proves that En check and lookup follow `policy->can_administer`. It needs nothing from the other children and should run early, because an En limitation found there would change EP-13's whole design. EP-13 M2 adds the administrator listing over the EP-10 catalog and the `administer` session capability, so it needs EP-10 complete. EP-13 M3 records administrative acts in EP-12's activity projection, so it needs EP-12 complete.

EP-14 runs last because it proves every route as a UI would use it. It needs all five earlier children complete.

The recommended sequence for one contributor is EP-9 M1, EP-13 M1, then the rest of EP-9, EP-10, EP-11 and EP-12 in either order, then EP-13 M2 and M3, and finally EP-14.


## Integration Points

The shared error contract is owned by EP-9. It lives in `hanmoto-api/src/Hanmoto/Api/Result.hs` and includes `Outcome`, `Responses`, `Problem`, `ProblemJson`, the problem catalog (one value per `code`, with its status and stable title) and the `ErrorFormatters` installed in `hanmoto-server/src/Hanmoto/Server/App.hs`. EP-10 through EP-13 add catalog entries for new codes and never construct a `Problem` by hand. Each code keeps one title. Existing codes such as `publication_unavailable`, `current_conflict` and `invalid_credentials` are carried forward verbatim, as the problem-details standard requires.

The OpenAPI generator and its conformance tests are owned by EP-9. The generator is `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`, the tests are `hanmoto-api/test/OpenApiTest.hs` and the artifact is `docs/openapi.json`. Every later plan adds its paths to the served-path list in that test, regenerates with `just openapi`, and commits the artifact. EP-9 changes the artifact to sorted, indented JSON with a trailing newline. A plan that lands a route without regenerating fails `just openapi-check`.

The Hurl workspace is owned by EP-9. It consists of `hurl-workbench.dhall` and `tests/api/` with one `.hurl` fragment per resource family. EP-9 supplies `tests/api/publications.hurl` and the unauthenticated perimeter checks. Later plans add their own fragments (`collaborators.hurl`, `shares.hurl`, `activity.hurl`, `administration.hurl`) and register them in the workspace. Fragments that need credentials read them from variables and never from checked-in files.

CORS is owned by EP-9. It is a WAI middleware in `hanmoto-server` applied to `/v1/...` and driven by the Settei setting `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`, read in `hanmoto-server/app/Standalone.hs`. The default is empty, which disables CORS. EP-14 sets the deployment value. New request headers need an entry in the middleware's allowed-header list, and response headers a UI must read need an entry in its exposed-header list.

The Relay plumbing is owned by EP-10. It covers the `relay-pagination`, `relay-pagination-servant` and `relay-pagination-hasql` released 0.1.1.2 and 0.2 cohorts (`^>=0.1.1.2 || ^>=0.2.0.0`), the `relay-pagination-conformance` test dependency, `hanmoto-api/src/Hanmoto/Api/Page.hs` (a `PageResponses` alias and the `PageOutcome` union with a hand-written `AsUnion` over 200 `Connection a` plus 400 `RelayPageError`, with the 401, 403, 404, 500 and 503 problem arms the management routes need, and the helpers `fromOutcome`, `invalidFilter` and `cursorRejected`). A malformed filter value answers the route's single 400 body, a `RelayPageError` with code `invalid_filter`, and the single `import Relay.Pagination.Servant.OpenApi` in the OpenAPI module. EP-11, EP-12 and EP-13 reuse these unchanged. Each paginated endpoint ships its own `testConformance` case. Paginated routes are exempted by name in the problem-media conformance test, because their 400 body is the released `RelayPageError`.

The publication catalog table `hanmoto.publication_catalog` and its writer in `hanmoto-core/src/Hanmoto/Publication/Store.hs` are owned by EP-10. The writer runs in the same transaction as `writeProjection`. The table's columns are `publication_id`, `title` (nullable, cleared on erasure), `status`, `owner`, `created_at`, `updated_at`, `current_revision`, `current_sequence` and `revision_count`. Erased publications keep a tombstone row. EP-10 also owns `hanmoto.publication_revisions`, the paged revision history written in the same transaction. The sort key is `(updated_at DESC, publication_id ASC)`, with a matching index. EP-13 reads this table for deployment-wide listings. Nothing else writes to it.

The session read `GET /v1/session` is owned by EP-10 in `Hanmoto.Session.Api` and `Hanmoto.Session.Handler`. Its DTO `SessionView` carries `subject`, `kind`, `accountableOwner` and `capabilities :: [Text]`, and EP-10 defines the capability `create_publication`. EP-13 adds `administer`. Clients must ignore capabilities they do not know, so adding one is not a breaking change. Per-publication capabilities on `PublicationDetail` follow the same convention. They use permission names without the `can_` prefix (`view`, `view_history`, `publish`, `manage`, `erase`, `share_internal`, `share_external`), are computed with one En `batch-check` call through a new `Authority.checkMany`, and are owned by EP-10. `PublicationDetail` nests `{summary, capabilities}`. Reading an archived publication requires `manage`, matching the specification's lifecycle rule.

The activity projection is owned by EP-12. It consists of the `hanmoto.publication_activity` table and a writer module `hanmoto-core/src/Hanmoto/Publication/Activity.hs` whose `recordActivity` statement runs inside an existing transaction. EP-12 calls it from the publication command path in `Store.hs`, from `ShareStore.activateShare` and `revokeShare`, and from role-journal completion. EP-13 M3 adds an `administrative` flag and a `view_granted` kind for administrator content access, widening the `kind` check constraint in its own migration. Each row carries a `source_key` unique per publication so the backfill and live writes never duplicate a fact. Erasure deletes a publication's activity details with its other descriptive rows, following ADR 003.

The En publication schema `config/publication.en` is owned by EP-13 for this initiative. EP-13 adds an `administrator` relation (people and the person-only `team#administrator_member` userset) and a `can_administer` permission on `publication_policy`, and a `policy` relation on `publication`. Each publication permission becomes `can_X = direct_X | policy->can_administer`, except `can_publish` and `can_redeem`, which stay direct. The `direct_*` permissions let Hanmoto tell an administrative act from a member's through a new `Authority.holdsDirectly`. A server-side reconciler, tracked in `hanmoto.publication_policy_links`, links existing publications to the policy. [MasterPlan 1](1-bootstrap-the-hanmoto-publication-service.md) EP-6 may add a `parent` relation to the same file. Whichever lands second rebases onto the other, and both re-run the En acceptance suite.

The management route tree is shared with MasterPlan 1. The tree is `hanmoto-api/src/Hanmoto/Api/Publication.hs` and its handlers are in `hanmoto-server/src/Hanmoto/Server/Management.hs`. [MasterPlan 1](1-bootstrap-the-hanmoto-publication-service.md) EP-4 (In Progress) owns the original management route tree, and MasterPlan 1 EP-6 extends it with project operations. This initiative changes `list` and `history` incompatibly: both become Relay connections. It also adds routes. EP-10 updates the `hanmoto` CLI in `hanmoto-client/app/Main.hs` and the server tests in `hanmoto-server/test/ManagementTest.hs` in the same change. Any MasterPlan 1 work that adds routes uses the EP-9 response tail and the EP-10 `Page` plumbing.

Migrations are shared. Application migrations are numbered files in `hanmoto-migrations/migrations/application/` and are listed in its `manifest` file. EP-10, EP-11 (if share-link columns are missing) and EP-12 each add one. The next free number is taken when the migration is written, not when the plan is written, and a plan whose number collides renumbers before merge.

The deployment test publications are shared. EP-14 owns the disposable stack and its fixtures. Earlier plans prove behavior with in-process tests and local Hurl runs, and they do not depend on the labs intranet deployment described in `docs/acceptance/2026-11-26-labs-intranet-deployment.md`.

Uncertain shared behavior has an early producer-to-consumer check for each risk. The arrow-through-lookup risk is owned by EP-13 M1, which shows that `POST /v1/lookup` for `can_view` returns a publication to a subject that holds only `publication_policy:hanmoto#administrator`, against the En version the deployment runs. The pagination-plumbing risk is owned by EP-10 M1, which passes `testConformance` against a real Warp server and the scratch PostgreSQL. The browser-boundary risk is owned by EP-9 M3, where a Hurl `OPTIONS` request from an allowed origin receives the CORS headers and one from another origin does not.

These cross-plan decisions should become ADRs. EP-9 owns "Speak one problem dialect and opt-in CORS at the management boundary". EP-10 owns "Page listings over a PostgreSQL catalog intersected with En lookup". EP-11 owns the role listing source and its pagination. EP-12 owns "Project erasable publication activity with the facts it describes". EP-13 owns "Administer publications through an inherited En policy relation", an amendment of ADR 005 covering the administrator relation, the exclusion of `can_publish` and the deployment-wide listing.


## Progress

All six ExecPlans are complete. The management API, catalog, resource listings, activity, inherited administrator permissions and the interface guide passed their acceptance checks. The final disposable stack verified both Hurl journeys and Chromium upload and origin enforcement. Nagare renders the browser allowlist on the API service when supplied. The optional labs run had no operator authorization.


## Surprises & Discoveries

On 2026-11-27, the creation research found that the existing management routes already use `NamedRoutes`, `MultiVerb` and a problem+json error tail (`hanmoto-api/src/Hanmoto/Api/Publication.hs`, `hanmoto-api/src/Hanmoto/Api/Result.hs`). EP-9 is therefore a conformance pass rather than a rewrite. The same research found that the listing routes are the largest standards gap. `list` pages by publication ID with `after` and `limit`, and `history` returns an unbounded JSON array.

The research also confirmed that En supports what EP-11 and EP-13 rely on. The En source at mori://shinzui/en provides `POST /v1/batch-check`, `POST /v1/lookup-subjects`, `POST /v1/relationships/query` (itself a `RelayPage 20 100` route) and arrow permissions written `relation->permission`. mori://shinzui/en/plans/77-make-lookup-follow-recursive-usersets-the-way-check-does records the lookup fix for recursive usersets and arrows. EP-13 M1 must still verify arrow lookup against the deployed En version. En has no release tags, so EP-13 records the commit it tested.

While drafting, EP-9 found that store errors currently all map to 503. It splits them into 503 for connection faults and 500 for decode faults, so every later child sees that split. EP-9 also moves the domain operation-key conflict from `publication_conflict` to the existing `operation_key_conflict` code. EP-11 found that `postProvider` in `hanmoto-server/src/Hanmoto/Server/ProviderHttp.hs` cannot send a query string, so it adds a `queryProvider` beside it. EP-11 still needs to verify that the management En credential may call `relationships/query`.


## Decision Log

- Decision: Administrators are subjects holding `administrator` on `publication_policy:hanmoto` in En. Every publication links to that policy through a `policy` relation, so every publication permission except `can_publish` and `can_redeem` also admits `policy->can_administer`. Administrators can view content, and operators grant the relation directly in En. The API only reports it.
  Rationale: The user chose "manage and view content" and "En relation" on 2026-11-27. Putting the grant in En keeps En the single decision point under ADR 005, so the existing per-publication routes serve administrators unchanged and listings stay correct. Excluding `can_publish` keeps administrators from authoring revisions under another person's publication.
  Date: 2026-11-27.

- Decision: Make the `list` and `history` routes Relay connections now, as a breaking change, and update the CLI and tests in the same change. Do not keep the old routes alongside.
  Rationale: The service is Experimental and its only typed consumers are in this repository (`hanmoto-client`). The Relay standard forbids offset or ID-ordered paging, and keeping two dialects would leave the UI with two decoders.
  Date: 2026-11-27.

- Decision: Browser clients upload through the proxied `PUT /v1/publications/{publication}/uploads/{upload}/{digest}` route. Direct signed uploads remain for the CLI and agents.
  Rationale: Signed URLs point to the Nagare-provisioned bucket, whose CORS policy Hanmoto does not control. Bucket CORS would be a new platform request. EP-14 verifies the proxied path from a browser origin.
  Date: 2026-11-27.

- Decision: Use a separate acceptance child (EP-14) for the live user and administrator journeys and the UI developer guide.
  Rationale: Every earlier child proves its own routes in process and with local Hurl. The journeys need a real Shomei and En stack, deployment CORS configuration and cross-route documentation that no single earlier child owns.
  Date: 2026-11-27.

- Decision: Reconcile the child drafts on these shared names. The 500 arm is `InternalFault`, the page union is `PageOutcome`, and the Cabal build selects the 0.2 Relay cohort. The package bounds also support the retained Nix channel's 0.1.1.2 cohort. Collaborators are listed per role at `GET /v1/publications/{publication}/roles/{role}`. Every paginated route has exactly one 400 body (`RelayPageError`, including `invalid_filter`). Each ADR takes the next free number in `docs/adr/` when it is written.
  Rationale: The drafts settled these facts against the tree. `ShareAudience` already has an `Internal` constructor that `Management.hs` imports unqualified. Hackage published relay-pagination 0.2.0.0 on 2026-11-18, and it fits Hanmoto's hasql and OpenAPI versions. En's relationship query filters on at most one relation, so a combined role list would return short pages that still claim a next page. Several children write ADRs, and fixed numbers would collide.
  Date: 2026-11-27.

- Decision: Backfill existing publications' policy links with a reconciler that starts at server boot, instead of a one-shot command. Backfill activity with the one-shot `hanmoto-backfill-activity` executable.
  Rationale: The policy link must exist before an administrator can see older publications, and the server binary has no general command line. A boot-time reconciler needs no extra Nagare job. Activity backfill decodes Keiro events with the Haskell codec, which cannot run as SQL in a migration. It runs once and is idempotent through `source_key`.
  Date: 2026-11-27.


## Outcomes & Retrospective

The combined API is ready for person and administrator interfaces. The delivered contract includes Relay catalogs and session capabilities, paginated publication resources, erasable activity and inherited administrator audit. `just interface-test` proved the Hurl workflows and browser proxy upload with real Shomei, En and PostgreSQL. The allowlist and direct-role negative checks proved the browser and administrator boundaries. The deployment render passed with browser origins configured and with the default closed configuration.

The cross-plan implementation decisions are recorded in [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md), [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md), [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md), [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md), and [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md). Provider access and the exact wire contract are documented in the [interface guide](../user/build-a-management-interface.md) and [OpenAPI](../openapi.json).

The Nix channel's Relay cohort and the released Hurl Workbench schema required compatibility work. The application supports both checked Relay cohorts, and the disposable runner supplies bindings and uses workspace-root fixtures with the installed Workbench release. [FRIC-15](../friction-log/15-the-nix-application-scope-selected-the-older-relay-cohort.md) · [FRIC-17](../friction-log/17-released-hurl-workbench-lacks-generated-bindings-and-suite-file-roots.md)
