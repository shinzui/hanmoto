---
id: 39
slug: prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders
title: "Prove collection journeys against real providers and document them for interface builders"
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
      at: 2026-12-25T15:14:27Z
      verdict: "changes-requested"
      note: "Account for reused upload digests, capture expected CLI failures with stderr, and exclude the known perimeter fixture from the token check. Include repository-publish-test in M1 acceptance."
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:39:23Z
      mode: "update"
      note: "Reuse staged files, capture sanitized CLI failures, test lost replies and narrow the bearer fixture exception."
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T16:15:28Z
      mode: "implement"
      note: "Record two live journeys, the negative control, worktree recovery, rollout behavior and the consumer handoff."
---

# Prove collection journeys against real providers and document them for interface builders

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

The four earlier plans of this initiative add collections to Hanmoto. A collection is a container with a title, an owner and roles, and whoever holds a role on it holds the same role on every publication placed in it. Each of those plans proves its own part with in-process tests against a fake authorization service, and one of them proves the authorization schema against a real En in isolation. Nobody has yet shown the whole feature the way a person meets it: with a real Shomei sign-in token, a real En decision behind every request, the built `hanmoto` binary, and authored content loaded through the content gateway. Nobody has told interface builders or operators how to use it either.

After this plan, `just interface-test` also walks a collection journey against a disposable stack with real Shomei, En and PostgreSQL. A person creates a collection, grants a second person Viewer on it, and publishes a page into it. The second person, who holds no role on that page, finds it in their listing, opens its content, and is refused when they try to retitle it. Removing the page from the collection ends their access on the next request. The same run covers a team as a collection's Viewer, an agent publishing straight into a collection, a move between two collections, the difference in the audit between a collection manager and a deployment administrator, a collection owner being refused erasure, deletion of a collection, and the same functions driven through the CLI.

The plan also writes the documents that let others build on the feature. The API reference and the interface guide gain collection sections that the web console's authors can work from. The two operator runbooks explain that the En schema must be live before the server that needs it. The capability catalog gains an entry with its evidence. The plan ends by recording what the TypeScript client and the web console must pick up, without changing either repository.

To see it working, set the provider binary paths and run `just interface-test`. The last line it prints names the collection journey and the collection CLI leg as passed.


## Progress

- [x] (2026-12-25) M1: `just interface-test` passes the new `collection-journey` Hurl recipe, the collection CLI leg and the schema-order probe against a disposable stack with real Shomei, En and PostgreSQL, and still passes the person journey, the administrator journey and the Chromium check. `just repository-publish-test` passes with the worktree recovery and refusal cases for `publish --collection`. IR-6 is marked completed with its evidence. The En and Shomei commits used are recorded in Outcomes & Retrospective.
- [x] (2026-12-25) M2: The API reference, the interface guide, both operator runbooks and a new capability entry describe collections and pass `just docs-check`. The hand-off note in Outcomes & Retrospective names the Hanmoto commit, the twelve operation identifiers and the routes the console's fake Hanmoto needs.


## Surprises & Discoveries

The earlier collection smoke recipe used an invalid assertion and lower-case request role. The runner now also exercises both standalone collection recipes, including the fixed Viewer request.


## Decision Log

- Decision: The collection journey is its own Hurl recipe, `collection-journey`, run by the Python runner after the administrator journey. It is not added to the `interface` suite.
  Rationale: The `interface` suite in `hurl-workbench.dhall` holds only the person journey, which asserts exact page sizes of the owner's catalog and must see nothing else. The administrator journey already runs as a separate recipe because it needs state the runner prepares first. The collection journey needs the same kind of preparation: two more people and a team seeded in En. Running it last keeps both earlier journeys' assertions untouched. `just interface-test` remains the one command that runs all of them.
  Date: 2026-12-23.

- Decision: The CLI leg, the agent leg and every content load live in `tests/acceptance/interface-workflows.py`, not in Hurl.
  Rationale: They need the built `hanmoto` binary, a machine token minted from Shomei, and requests to the content gateway with a `Host` header and a redirect. The existing runner already does all three for the administrator journey. Hurl keeps the pure API steps, where a failure names its request.
  Date: 2026-12-23.

- Decision: "The recipient opens the original member link" is proved with bearer tokens. The runner loads the viewer page at the path of the `viewerUrl` the publisher was given, asks for a view grant on that exact revision with the recipient's own token, and loads the authored content through the gateway.
  Rationale: That is what the viewer page does on a signed-in reader's behalf. Browser sign-in over HTTPS has its own acceptance run, `just member-viewer-test`, and adding it here would double the run time without testing anything about collections or roles.
  Date: 2026-12-23.

- Decision: The runner boots a second, short stack whose En has the schema without collections, and the runbook's statement of what fails when the rollout order is reversed is written from what that probe observes.
  Rationale: [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) requires the schema to reach En before the server. Operators need to know what a mistake looks like, and the earlier adapter probe does not exercise the management routes. The probe is one extra stack start and four requests.
  Date: 2026-12-23.

- Decision: Besides the four pages the MasterPlan assigns to this plan, it adds one short paragraph each to `docs/user/publish-and-revise.md` and `docs/user/share-a-publication.md`, and it rewords every use of "collection" for analytics gathering in the two runbooks as well as in the API reference.
  Rationale: Those two guides are where a publisher learns how to give named people access, and no plan owns them. Leaving the analytics wording in the runbooks would keep the ambiguity the MasterPlan asked this plan to remove.
  Date: 2026-12-23.

- Decision: This plan does not perform the ADR distillation for the whole MasterPlan. It checks the collection ADR against what the live journey observes and amends it only where they differ.
  Rationale: The pass across all five child plans belongs to the MasterPlan's completion step, which also triages friction and closes the registry. This plan changes tests and documents and is expected to add no durable decision of its own.
  Date: 2026-12-23.


## Outcomes & Retrospective

On 2026-12-25 two consecutive interface runs passed against mori://shinzui/en at `7ba0a8ef750ac697f145270dfd4a5bef41916fbb` and mori://shinzui/shomei at `a7936639d4972a9065af186ecb44019dd185bad6`. The negative control failed on the missing collaborator in the first Viewer list, with no bearer value in the diagnostic. Restoring the grant passed the team, curator, administrator, agent, recipient, gateway and Chromium checks. The previous schema returned 200 for publication create/list/detail, 503 authorization_unavailable for collection create/list and 404 collection_unavailable for detail. Share, repository-publish, API validation and the literal bearer scan passed. The worktree checks confirm that a first refusal clears the item and an uncertain retry retains both keys, even after authority changes. IR-6 is complete. The full Cabal run exposed an outdated thumbnail fixture in publish recovery, [FRIC-31](../friction-log/31-publish-recovery-test-still-stores-legacy-thumbnails.md). All suites passed after updating the sample.


### Consumer handoff

The generated `docs/openapi.json` at `c7bd821ea0b94ab385dfc7b962b48226ab876dd7` is byte-identical to the document verified by `just openapi-check`. After that Hanmoto commit is pushed, `mori://shinzui/hanmoto-ts-client` can copy the document, update the provider pin and regenerate. Its current pin `0952d1a700316377b0cb47d9c808acd320964754` also lacks `setPublicationAnalytics` and `getRevisionThumbnail`, both included by regeneration.

Then `mori://shinzui/hanmoto-ui` can vendor the regenerated client and implement these operations in its fake Hanmoto.

| Method | Route | Operation |
| --- | --- | --- |
| GET | `/v1/collections` | `listCollections` |
| DELETE | `/v1/collections/{collection}` | `deleteCollection` |
| GET | `/v1/collections/{collection}` | `getCollection` |
| PATCH | `/v1/collections/{collection}` | `renameCollection` |
| PUT | `/v1/collections/{collection}` | `createCollection` |
| GET | `/v1/collections/{collection}/activity` | `listCollectionActivity` |
| PUT | `/v1/collections/{collection}/owner` | `transferCollectionOwner` |
| PUT | `/v1/collections/{collection}/roles` | `setCollectionRole` |
| GET | `/v1/collections/{collection}/roles/{role}` | `listCollectionRoles` |
| DELETE | `/v1/publications/{publication}/collection` | `clearPublicationCollection` |
| PUT | `/v1/publications/{publication}/collection` | `setPublicationCollection` |
| GET | `/v1/publications/{publication}/collection/roles/{role}` | `listInheritedPublicationRoles` |

In the fake, accept an optional `collection` ID in the `createPublication` draft and as a `listPublications` query parameter. Summaries and details include a nullable `collection` with an ID and a visibility-filtered title. Account for `create_collection` in session capabilities, `collection_changed` on publication activity and the collection problems described in the [API reference](../user/publication-api.md#collections).

A deployment using `mori://shinzui/kikan-en` needs a separate improvement request there. Its `hanmoto_publication` model lacks collection inheritance. The consumer repositories and the deployed Labs context are unchanged.

## Context and Orientation

Hanmoto is the publication service in this repository. Someone publishes an HTML file or directory as a *publication*. Each publish creates an immutable *revision*, and a *current* pointer chooses the revision readers see by default. Six Cabal packages hold the code: `hanmoto-api` (the HTTP contract as Servant route types, and the generated `docs/openapi.json`), `hanmoto-server` (handlers and executables), `hanmoto-client` (the typed client and the `hanmoto` CLI), `hanmoto-core`, `hanmoto-migrations` and `hanmoto-workers`.

Two external services decide who a caller is and what they may do. Shomei (mori://shinzui/shomei) is the identity provider. It issues bearer access tokens to people and to service accounts, and Hanmoto checks every token by calling Shomei's introspection endpoint. A person's subject looks like `user_…`. An agent is a service account's backing user, written `agent:user_…`, and it acts for one accountable person. En (mori://shinzui/en) is the authorization service. It stores relationships such as "person X is `viewer` of `publication:pub_…`" and answers permission questions against the schema in `config/publication.en`. Under [ADR 005](../adr/005-gate-management-on-publication-authority.md) Hanmoto never decides a permission itself. A deployment has one policy object, `publication_policy:hanmoto`. Its `member` relation says who may use Hanmoto at all, `creator` says who may create, and `administrator` names deployment administrators. Under [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) an administrator inherits every publication permission except publishing, and each activity entry carries `administrative: true` when the caller acted through that inherited authority and not through a role.

A *collection* is the new object this initiative adds. It has a title, an optional description, one owner and the roles owner, manager, editor, commenter and viewer. A publication belongs to at most one collection. An *inherited role* is a role a person holds on a publication only because they hold it on the publication's collection. A collection viewer can view every member publication, an editor can also publish to them, and a manager or owner of the collection manages them. Ownership is not inherited: only a publication's own owner and an administrator can erase it or transfer it. Roles granted on a publication itself and guest links keep working beside inherited roles. Placing an existing publication in a collection needs `can_manage` on the publication and `can_contribute` on the collection, removing it needs `can_manage` on the publication, and creating a publication directly in a collection needs `can_create` and `can_contribute`. Deleting a collection releases its publications and never erases them. These rules come from the Decision Log of the parent, [docs/masterplans/7-group-publications-into-collections-that-share-permissions.md](../masterplans/7-group-publications-into-collections-that-share-permissions.md), and from [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md), validated by [EP-35](35-inherit-publication-roles-from-an-en-collection-relation.md).

This plan is the last child of that MasterPlan and builds nothing in the service. It needs the other four children Complete in the MasterPlan's Exec-Plan Registry, and it uses the following from each.

- [docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md](35-inherit-publication-roles-from-an-en-collection-relation.md): `config/publication.en` contains `object collection` and the `collection->` terms on `publication`, and the plan's Surprises & Discoveries records the En commit that passed its gate.
- [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md): the `/v1/collections` routes, the session capability `create_collection`, and the problem codes `collection_id`, `collection_unavailable`, `collection_exists` and `collection_conflict`.
- [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md): the `/v1/publications/{publication}/collection` routes, the `collection` filter and field on publication listings and details, the optional `collection` in the create request, and the activity kind `collection_changed`.
- [docs/plans/38-manage-collections-and-roles-from-the-hanmoto-cli.md](38-manage-collections-and-roles-from-the-hanmoto-cli.md): the `hanmoto collection …` and `hanmoto roles …` commands, `hanmoto list --collection`, `hanmoto publish --collection`, and the offline topic `hanmoto help collections`.

The routes this plan exercises, with the authority each requires, are these. "Collection" below means the object, and `col_…` is a client-chosen TypeID with the prefix `col`, as `pub_…` is for publications.

```text
GET    /v1/collections                                        collections the caller can view; relation=any|owned|managed|editable, q
PUT    /v1/collections/{collection}                           create; needs can_create on the policy
GET    /v1/collections/{collection}                           detail with capabilities; needs can_view
PATCH  /v1/collections/{collection}                           rename; needs can_manage
DELETE /v1/collections/{collection}                           delete and release members; needs can_erase
GET    /v1/collections/{collection}/roles/{role}              role holders; needs can_manage
PUT    /v1/collections/{collection}/roles                     grant or revoke a role; needs can_manage
PUT    /v1/collections/{collection}/owner                     transfer ownership; needs can_erase
GET    /v1/collections/{collection}/activity                  collection audit; needs can_manage
PUT    /v1/publications/{publication}/collection              place or move; can_manage on the publication, can_contribute on the collection
DELETE /v1/publications/{publication}/collection              remove; can_manage on the publication
GET    /v1/publications/{publication}/collection/roles/{role} inherited role holders; can_manage on the publication
GET    /v1/publications?collection={collection}               the caller's visible publications in one collection
PUT    /v1/publications/{publication}  body with "collection" create directly in a collection
```

Every mutating route takes an `Idempotency-Key` header of 1 to 256 characters, and repeating a request with the same key and body returns the first result. Mutations on a collection answer `{"collection": "col_…", "changed": true}`. Membership changes answer `{"publication": "pub_…", "collection": "col_…", "changed": true}`, with `collection` null after a removal. A collection detail is `{"summary": {"collection", "title", "description", "owner", "createdAt", "updatedAt", "publicationCount"}, "capabilities": [...]}` with capability names `view`, `contribute`, `manage` and `delete`. A publication summary gains `collection`, which is null or `{"collection": "col_…", "title": "…"}`, and the `title` is null when the caller cannot view the collection. On a publication detail the summary is nested, so the field is `summary.collection`. Role requests and role holders reuse the publication shapes: `{"principal", "role", "present"}` with `role` capitalized (`Viewer`, `Editor`, `Manager`, `Commenter`), and holders as `{"subject", "subjectKind", "role"}` with the role in lower case. List routes return the Relay page shape used everywhere in this API: `edges`, each with a `node` and a `cursor`, and `pageInfo`. A caller denied on a publication receives 403 with the problem code `permission_denied`. A collection that is absent, deleted or not visible to the caller answers 404 `collection_unavailable`. Before writing any request, confirm these names in `docs/openapi.json` as Concrete Steps shows. If a name differs, the owning plan changed it: use the name in `docs/openapi.json` and record the difference in Surprises & Discoveries.

The *disposable stack* is a set of real processes that one test run starts and removes. `tests/acceptance/standalone_stack.py` defines it. `start_stack` creates a temporary PostgreSQL cluster with databases `hanmoto`, `en` and `shomei`, runs both migrators, then boots Shomei, En, `hanmoto-server` and `hanmoto-gateway` on free loopback ports, in that order. En is started with `EN_SCHEMA_PATH` set to this working tree's `config/publication.en`, so the schema edited by plan 35 is loaded before the server starts, which is the order a deployment must follow. The returned `StandaloneStack` offers `add_person(email)`, which creates a Shomei user and returns a `PersonFixture` with `token` and `subject`, and `seed(*tuples)`, which writes relationships straight into En with its read-write key. `en_object` and `en_tuple` build the tuple JSON, `oracle` calls Shomei's OAuth endpoints, `service_account` creates a service account, `request` makes one HTTP request and asserts its status, and `run` runs a binary. The stack reads provider binaries from `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER` and `EN_MIGRATE`, and Hanmoto binaries from `HANMOTO_SERVER`, `HANMOTO_GATEWAY`, `HANMOTO_MIGRATE` and `HANMOTO_CLI`.

`tests/acceptance/interface-workflows.py` is the runner behind `just interface-test`. Its `exercise` function starts the stack, creates the people `owner`, `collaborator` and `administrator`, seeds `owner` as `member` and `creator`, `collaborator` as `member`, and `administrator` as `member` and `administrator` of the policy, and then calls `person_journey`, `administrator_journey` and `browser_check`. Its `hurl` helper runs `hurl-workbench test` with `--allow-mutating`, passes plain values as `--variable` and tokens through a temporary `--secrets-file`, limits the whole run to 120 seconds, and redacts secrets from any failure it prints. `publication_id()` makes a fresh `pub_…` TypeID. `verify_administrator_content` asks for a view grant and loads the content through the gateway, following one redirect with the grant's `Host` header. The `interface-test` recipe in `justfile` builds the four Hanmoto executables, exports their paths, installs Playwright for the Chromium check and runs the runner. `tests/acceptance/standalone-management.py` shows the two things this runner does not yet do: minting a machine token for an agent with `service_account` and `oracle`, and seeding the agent's `member`, `creator` and `responsible_person` tuples.

Hurl is a tool that runs HTTP requests written in plain text files and asserts on the responses. `hurl-workbench` (mori://shinzui/hurl-workbench) composes such files through the workspace `hurl-workbench.dhall` at the repository root. A *fragment* is one Hurl file. A *workflow* is an ordered list of fragments with the parameters they need, and values captured by an earlier request are available to later ones. A *recipe* is a workflow with a safety class, and a `Mutating` recipe runs only with `--allow-mutating`. A *suite* is a list of recipes. The workspace declares each parameter once, and a `Secret` parameter is bound at run time and never committed. The existing journeys are the fragments under `tests/api/journeys/`, the workflows and recipes `person-journey` and `administrator-journey`, and the suite `interface`, which holds only the person journey. The upload fixtures are `tests/api/journeys/fixtures/index.html`, whose body contains the text `First interface revision`, and `style.css`.

Teams and agents are provisioned in En, not in Hanmoto. A team's principal is written `team:<name>`, and that whole string is its En object identifier (`parseSubject` in `hanmoto-server/src/Hanmoto/Server/En.hs`). A team may be granted a role only when the tuple `publication_policy:hanmoto#team@team:<that identifier>` exists, and its people are the `member` tuples on the team object. An agent needs `member` and `creator` on the policy and one `responsible_person` tuple on its own `agent` object. That person becomes the owner of what the agent creates.

The documents live in two OKF bundles. OKF is the Open Knowledge Format: Markdown pages with typed frontmatter, validated against a *profile*, which is a Dhall file that declares the page types and their required fields. `docs/user/` uses `docs/user/profile.dhall` and holds `publication-api.md` (DOC-3, the API reference), `build-a-management-interface.md` (DOC-7, the guide for interface authors), `operate-standalone.md` (DOC-2) and `deploy-on-nagare.md` (DOC-6), the two operator runbooks, and the guides `publish-and-revise.md` (DOC-4) and `share-a-publication.md` (DOC-5). `docs/capabilities/` uses `docs/capabilities/profile.dhall` and holds one page per implemented capability, `CAP-1` to `CAP-8`, each with an `interface` list and `evidence` entries. Each bundle has an `index.md` and a `log.md` that must gain an entry when a page changes. `just docs-check` validates both bundles strictly, including the logs. The `okf` CLI allocates handles (`okf id next`), appends log entries (`okf log add`) and writes indexes (`okf index`).

The rollout rule the runbooks must state comes from [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md): the schema reaches En before the Hanmoto server that depends on it. En's own operator guide, at the project-relative path `docs/user/service-and-operations.md` in mori://shinzui/en (its artifact-level URI is pending), documents `en-server check-schema PATH`, which exits 0 when a candidate schema strands no stored relationship, and the reload of `EN_SCHEMA_PATH` on `SIGHUP`. It classifies adding an object type or a relation as compatible, and editing a permission's expression as a change of behavior that the check does not flag. On Nagare (mori://shinzui/nagare) a tenant's schema is declared in the operator's context as `NAGARE_EN_TENANT_<NAME>_SCHEMA` and changes when the platform is planned, which restarts the En that gates every sign-in; mori://shinzui/nagare/okf/user-documentation/concepts/DOC-10 describes it. Labs runs this repository's schema as the En tenant `hanmoto`. The operator repository mori://tan/tan-ng-labs keeps a synchronized copy at the project-relative path `contexts/en/hanmoto.en` (artifact-level URI pending), as [docs/plans/18-roll-out-the-hanmoto-member-experience-on-labs.md](18-roll-out-the-hanmoto-member-experience-on-labs.md) records, and `docs/acceptance/2026-11-28-labs-events-release.md` shows the evidence form: the review identifier and the hash of the live `tenant-hanmoto.en` matched against `config/publication.en`.

Three consumers sit outside this repository and are not changed here. mori://shinzui/hanmoto-ts-client is generated from a pinned copy of `docs/openapi.json`. mori://shinzui/hanmoto-ui, the web console, vendors a built copy of that client and tests against a fake Hanmoto of its own. mori://shinzui/kikan-en holds a separate publication model that no Hanmoto deployment uses.

Other ADRs that bear on this plan: [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) says content is opened through a view grant on a separate origin, which is why the runner loads content through the gateway. [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) says every management error is a problem document with a `code`, which the journey asserts on. [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) and [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md) explain why listings are a database page intersected with En lookup and why role holders are read from En one role at a time, which is the shape the collection and inherited role listings reuse. [ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md) keeps role changes out of the public event family, so the documents must say collections produce no `hanmoto.v1` facts. No cross-repository ADR applies.


## Plan of Work

The work has two milestones. M1 changes the test assets, their README and the IR-6 evidence and status. M2 changes only documents. If a journey step fails because a route misbehaves, fix the route in the code of the plan that owns it, with a test there, and record the defect in Surprises & Discoveries with that plan's path. Do not weaken the assertion.


### Milestone 1: the collection journey with real providers

At the end of this milestone `just interface-test` runs, after the two existing journeys, a Hurl recipe that walks collections through the API, a CLI leg that walks them through the built binary, and a probe of the reversed rollout order. Require two passing runs, a negative control with the collaborator's grant removed and a passing `just repository-publish-test`.

**The runner.** In `tests/acceptance/interface-workflows.py`, generalize `publication_id()` into a helper that takes a prefix, so the runner can also make `col_…` identifiers, and keep `publication_id()` as a call to it. In `exercise`, create two more people with `services.add_person`: `curator`, who will manage and later own a collection, and `teammate`, who belongs to a team. Add to the existing `services.seed` call a `member` tuple on the policy for each of them, the team's link `en_tuple(POLICY, "team", "team", "team:reviewers")`, and the team's membership `en_tuple(en_object("team", "team:reviewers"), "member", "person", teammate.subject)`. Then mint an agent the way `tests/acceptance/standalone-management.py` does: create a service account with `service_account(services.admin, "Collection agent", SCOPE)`, obtain a machine token from `oracle(services.shomei_port, client, "token", {"grant_type": "client_credentials", "scope": SCOPE})`, read its subject by introspecting it with `services.introspector`, and seed `member` and `creator` on the policy for `agent:<subject>` and `responsible_person` on that agent object naming the owner. Call the new journey after `administrator_journey` and before `browser_check`, and change the final message to name it. Add every new token to the `secrets` dictionary that `hurl` receives, so `redact` covers it.

**The workspace.** In `hurl-workbench.dhall`, declare the plain parameters `collection_a`, `collection_b`, `collection_page`, `curator_subject` and `team_principal`, and the secret parameters `curator_token` and `teammate_token`. Register the fragment `collection-journey` at the new path `tests/api/journeys/collections.hurl`, a workflow `collection-journey` holding that one fragment, and a `Mutating` recipe of the same name. The workflow's parameters are the seven new ones plus the existing `base_url`, `journey_key`, `owner_subject`, `collaborator_subject`, `owner_token`, `collaborator_token`, `administrator_token`, `html_digest`, `html_size`, `css_digest` and `css_size`. Leave the `interface` suite as it is. The runner binds `collection_a` and `collection_b` to fresh `col_…` identifiers, `collection_page` to a fresh `pub_…` identifier, `team_principal` to `team:reviewers`, and the digests and sizes the way `person_journey` computes them, then runs `("recipe", "collection-journey")` through `hurl`. Add one paragraph to `tests/api/README.md` saying that this recipe needs the people, team and tokens the runner prepares and is run by `just interface-test`.

**The Hurl journey.** Write `tests/api/journeys/collections.hurl` as the following steps, in this order. Each step is one or a few requests, and each mutation sends `Idempotency-Key: {{journey_key}}-<a step name>`. Model the request syntax on `tests/api/journeys/person-upload.hurl` and `tests/api/journeys/administrator.hurl`.

The session shows who may create. `GET /v1/session` as the owner lists `create_collection` in `capabilities`, and as the collaborator, who is a member but not a creator, it does not.

The owner creates the first collection. `PUT /v1/collections/{{collection_a}}` with `{"title": "Board reviews"}` returns 200 with `collection` equal to `{{collection_a}}` and `changed` true. Capture the body, repeat the request with the same key, and assert the body is identical. `GET /v1/collections/{{collection_a}}` as the owner returns `summary.title` "Board reviews", `summary.owner` equal to `{{owner_subject}}`, `summary.publicationCount` 0, and `capabilities` containing `view`, `contribute`, `manage` and `delete`. The same request as the collaborator returns 404 with `code` `collection_unavailable`.

The owner grants three roles with `PUT /v1/collections/{{collection_a}}/roles`: `Viewer` to `{{collaborator_subject}}`, `Viewer` to `{{team_principal}}`, and `Manager` to `{{curator_subject}}`, each with `"present": true`. `GET /v1/collections/{{collection_a}}/roles/viewer` as the owner then lists both the collaborator and the team among `edges[*].node.subject`, and the team's node has `subjectKind` "team". As the collaborator, `GET /v1/collections/{{collection_a}}` now returns 200 with `capabilities` containing `view` and not `contribute`, `manage` or `delete`, and `GET /v1/collections` contains the collection, while `GET /v1/collections?relation=owned` does not. As the owner, `?relation=owned` and `?q=Board` both contain it.

The owner publishes a page into the collection. `PUT /v1/publications/{{collection_page}}` with `{"title": "Board pack", "collection": "{{collection_a}}"}` returns 200. Prepare the same manifest as `person-upload.hurl`. The earlier person journey already stored both digests in this stack. `missingDigest` in `hanmoto-core/storage/Hanmoto/Publication/Storage/Publish.hs` checks the shared blob store. Assert that `missing` is empty, skip the staging PUTs and publish the returned upload ID with the same operation key as preparation. Capture the revision as `collection_revision`.

The second person now has the page without any role on it. As the collaborator, `GET /v1/publications?collection={{collection_a}}` contains `{{collection_page}}`, and so does the unfiltered `GET /v1/publications`. `GET /v1/publications/{{collection_page}}` returns 200 with `capabilities` containing `view` and not `manage`, `summary.collection.collection` equal to `{{collection_a}}` and `summary.collection.title` "Board reviews". `POST /v1/publications/{{collection_page}}/revisions/{{collection_revision}}/view-grant` returns 200 with a `url`. `PATCH /v1/publications/{{collection_page}}` with a new title returns 403 with `code` `permission_denied`. As the teammate, whose only path is the team, `GET /v1/publications/{{collection_page}}` returns 200.

The owner can see who inherits access. `GET /v1/publications/{{collection_page}}/collection/roles/viewer` as the owner lists the collaborator and the team. The same request as the collaborator returns 403. `GET /v1/publications/{{collection_page}}/roles/viewer` as the owner returns no edges, which shows inherited holders are not mixed into the direct listing.

A collection manager acts with an ordinary role. As the curator, the page's detail has `capabilities` containing `manage` and not `erase`. `POST …/archive` returns 200, and `GET …/activity?kind=archived&first=1` returns a first entry with `kind` "archived", `actor` equal to `{{curator_subject}}` and `administrative` false. The feed is newest first, and the `kind` filter keeps the view grants the readers requested out of the way. The curator restores it with `POST …/restore`.

An administrator acts through the policy. As the administrator, who holds no role anywhere, `GET /v1/collections/{{collection_a}}` returns 200 with `capabilities` containing `manage` and `delete`. `POST /v1/publications/{{collection_page}}/archive` returns 200, and the owner's `GET …/activity?kind=archived&first=1` returns a first entry with `kind` "archived" and `administrative` true. The owner restores it.

Removal ends inherited access. `DELETE /v1/publications/{{collection_page}}/collection` as the owner returns 200 with `publication` equal to the page, `collection` null and `changed` true. The collaborator's `GET /v1/publications/{{collection_page}}` returns 403 `permission_denied`, their `?collection={{collection_a}}` listing no longer contains the page, the collection's `summary.publicationCount` is 0, and the owner's `GET …/activity?kind=collection_changed&first=1` has a first entry of that kind.

The owner puts the page back. `PUT /v1/publications/{{collection_page}}/collection` with `{"collection": "{{collection_a}}"}` returns `collection` equal to `{{collection_a}}` and `changed` true, a repeat with the same key returns the identical body, and the collaborator's detail request returns 200 again.

A second collection changes hands. The owner creates `{{collection_b}}` titled "Archive" and transfers it with `PUT /v1/collections/{{collection_b}}/owner` and `{"owner": "{{curator_subject}}"}`. As the curator, its detail shows `summary.owner` equal to `{{curator_subject}}` and `capabilities` containing `delete`. The curator grants the owner `Editor` on it, so the owner may contribute to it whatever the transfer left them.

The owner moves the page. `PUT /v1/publications/{{collection_page}}/collection` with `{"collection": "{{collection_b}}"}` returns `collection` equal to `{{collection_b}}`. The collaborator and the teammate, who hold roles only on the first collection, each get 403 on the page. The owner's detail shows `summary.collection.collection` equal to `{{collection_b}}`. The first collection's `publicationCount` is 0 and the second's is 1. `GET /v1/collections/{{collection_a}}/activity?first=20` as the owner contains the kinds `created`, `role_changed`, `publication_added` and `publication_removed`.

A direct role does not reveal the collection's title. The owner grants the collaborator `Viewer` on the page itself with `PUT /v1/publications/{{collection_page}}/roles`. The collaborator's detail returns 200 with `summary.collection.collection` equal to `{{collection_b}}` and `summary.collection.title` null.

A collection's owner cannot erase or take a member publication. As the curator, who now owns the collection the page is in and holds no role on the page, the detail's `capabilities` contain `manage` and not `erase`, `DELETE /v1/publications/{{collection_page}}` returns 403 `permission_denied`, and `PUT /v1/publications/{{collection_page}}/owner` naming the curator returns 403.

Deleting a collection releases its publications. `DELETE /v1/collections/{{collection_b}}` as the curator returns 200 with `changed` true. `GET /v1/collections/{{collection_b}}` then returns 404 `collection_unavailable`, and the curator's `GET /v1/collections` no longer contains it. The owner's detail of the page returns 200 with `summary.status` "active" and `summary.collection` null. The curator's request for the page returns 403, and the collaborator's returns 200, because the direct role survives.

Last, `GET /v1/collections` without a token returns 401 with `Content-Type` `application/problem+json` and `code` `invalid_credentials`.

**The CLI leg.** Add a function to the runner, called right after the Hurl journey, that drives successful commands from `os.environ["HANMOTO_CLI"]` through `run`, with `HANMOTO_ENDPOINT` set to the server origin and `HANMOTO_TOKEN` set to the acting token, as `administrator_journey` already does for `publish`. Every successful command prints JSON on standard output, and a list command prints one JSON array, as `hanmoto list` does today. The flag spellings below follow the options the CLI already has (`--publication`, `--title`, `--operation-key`) and the request field names (`--principal`, `--role`). Confirm each with `hanmoto collection --help`, `hanmoto roles --help` and `hanmoto help collections`, and use what plan 38 shipped. The leg does the following and asserts each result.

As the owner, `hanmoto collection create --title "CLI collection"` returns a `collection` identifier, which the leg keeps. `hanmoto collection roles grant COLLECTION --principal agent:<subject> --role editor` and `--principal team:reviewers --role viewer` succeed, and `hanmoto collection roles list COLLECTION --role viewer` contains `team:reviewers`.

The agent publishes straight into the collection for its accountable owner. With the machine token, `hanmoto publish agent.html --title "Agent page" --collection COLLECTION` returns a `publication`, a `revision` and a `viewerUrl`. Through the API, the owner's detail of that publication shows `summary.owner` equal to the owner's subject and `summary.collection.collection` equal to the collection, and `GET …/current` shows `author` equal to `agent:<subject>`. The teammate, who has never been named on the page, opens it: reuse `verify_administrator_content` under a neutral name, with the teammate's fixture and the text written into `agent.html`.

As the teammate, `hanmoto list --collection COLLECTION` contains the agent's publication and `hanmoto collection show COLLECTION` has `capabilities` containing `view`. As the owner, `hanmoto roles list --publication PUB --role viewer --inherited` contains `team:reviewers`.

For expected CLI refusals, use a local helper based on `subprocess.run` with captured text streams, a bounded timeout and `check=False`. The existing `standalone_stack.run` raises on nonzero exit and drops stderr. As in that helper, remove the inherited `HANMOTO_SERVER` binary path and supply the acting token and endpoint. Require nonzero exit, empty stdout and parse stderr as JSON to check the problem and guidance. Redact secrets before reporting any diagnostic.

The publication role commands of [IR-6](../improvement-requests/manage-publication-roles-with-the-cli.md) are proved on a page outside any collection. The owner publishes `direct.html` and keeps `publication`, `revision` and `viewerUrl`. The collaborator's view-grant request for that revision returns 403. `hanmoto roles grant --publication PUB --principal <collaborator subject> --role viewer` succeeds, and `hanmoto roles list --publication PUB --role viewer` contains the collaborator. The collaborator then opens the original link: a `GET` of the `viewerUrl` path returns the viewer page, and a view grant under the collaborator's own token leads to the authored text through the gateway. That is IR-6's AC-1. `hanmoto roles revoke` with the same arguments succeeds, the listing no longer contains the collaborator, and the collaborator's next view-grant request returns 403 with `code` `permission_denied`. That is AC-2. AC-4 and the refusal of a caller without management permission are proved in-process by plan 38 in `hanmoto-server/test/CliAcceptance.hs` and are not repeated here. The other half of AC-3 is observed here, because the in-process fixture only models it: seed one more Shomei person who holds no `member` tuple on `publication_policy:hanmoto`, and as the owner run `hanmoto roles grant` for that person. The command exits non-zero, the JSON on standard error has `code` `permission_denied` and the `guidance` text plan 38 added about the recipient's membership, and the Viewer listing is unchanged.

Membership through the CLI closes the leg. `hanmoto collection add COLLECTION --publication PUB` places the direct page in the collection and the teammate's detail request for it returns 200. `hanmoto collection remove --publication PUB` takes it out and the teammate gets 403. `hanmoto collection delete COLLECTION` succeeds, after which the owner's detail of the agent's page shows `summary.collection` null and the teammate's request for it returns 403.

**The worktree rules of `publish --collection`.** In `tests/acceptance/repository-publish.py` use fresh paths in the scratch repository, `invoke(..., remember=True)` on the first attempt, and the existing proxy on deployment A. Inspect the pending item for that path and endpoint, including its ID, both keys and saved collection. Use the second enrolled person to create collections and grant or revoke Editor for the author.

1. Drop a successful publication PUT response with `proxy.drop`. Confirm changing or dropping the collection option is refused locally without changing the saved item. Restore responses and repeat the original command. Expect the reserved ID, sequence 1, the intended collection and no pending item.
2. Repeat the lost-reply case, then revoke Editor on the collection before retrying. As publication owner the author still has publishing authority. Expect receipt replay and a successful publish to the same ID with one membership activity. Repeat after the other person deletes the collection. The same publication finishes uncollected and the retry does not restore the link.
3. On a first create, target an invisible collection and then a Viewer-only collection. Assert exit 1, respectively `collection_unavailable` and `permission_denied`, and no saved item. Retry each input without the flag and verify success.
4. Extend the test proxy with a one-shot response before forwarding a publication PUT. Simulate a 409 `collection_conflict` problem using the server's shape. Assert a first-attempt refusal clears that path and a later publish can proceed. For each of the three collection refusal codes, inject the response instead on a retry after a dropped success. Verify the original item and keys survive unchanged. Restore forwarding, retry and verify one publication with the reserved ID. Reset all proxy hooks between cases.

**Closing IR-6.** Plan 38 leaves [IR-6](../improvement-requests/manage-publication-roles-with-the-cli.md) `in-progress`, because two of its verifications need the recipient's own session through real providers. When the CLI leg above passes, all four criteria have evidence: AC-1, AC-2 and the membership half of AC-3 from this leg, and AC-4 with the rest of AC-3 from the checks plan 38 recorded in its Outcomes & Retrospective. Then set `status: completed`, `completedAt` and `resolution` in the request's frontmatter, following the completed request `docs/improvement-requests/list-share-links-across-publications.md`, add an Update line to `docs/improvement-requests/log.md`, and validate the bundle with `okf validate docs/improvement-requests --profile docs/improvement-requests/profile.dhall --profile-enforce --log-enforce`. `just docs-check` does not cover that bundle.

**The schema-order probe.** Give `start_stack` in `tests/acceptance/standalone_stack.py` an optional keyword `schema_path` that defaults to `ROOT / "config/publication.en"` and is used for `EN_SCHEMA_PATH`. The runner's entry point holds one `with` block around `exercise`; add a second block after it, so the probe runs once the first stack is gone. In it, write a schema without collections into the new temporary directory. Derive it from the current file by removing the `object collection { … }` block, the line `relation collection: collection`, and every `collection->…` term with its leading `|`, adapting the text match to the layout plan 35 used, and assert that the word `collection` no longer occurs in the result. Preserve any deployment membership policy additions from [EP-34](34-manage-deployment-membership-with-the-hanmoto-cli.md). Start a second stack with it and with one person seeded as `member` and `creator`. Create, list and read a publication and print each status; 200 is expected for all three. Assert that creation and `GET /v1/collections` each return 503 `authorization_unavailable`. `GET /v1/collections/<that id>` must return 404 `collection_unavailable` because creation did not commit a collection row. Print the status and `code` of each collection request. Those observed values are what M2 writes into the runbook. If the create succeeds, the server does not fail closed: stop and fix it in the code of plan 36. If a publication request fails, the reversed order breaks more than collections: keep the run failing until the cause is understood, record it in Surprises & Discoveries, and have the runbook say so.


### Milestone 2: the documents and the hand-off

At the end of this milestone a console author can build collection screens from `docs/user/build-a-management-interface.md` and `docs/openapi.json` alone, an operator knows the rollout order and what a mistake looks like, and the capability catalog lists collections with evidence. Acceptance is `just docs-check` passing and a read-through against the checks in Validation and Acceptance.

**The API reference**, `docs/user/publication-api.md`. In the Management section, replace "The publication ID identifies the collection." with a sentence that says the publication ID identifies the publication and its whole revision history, and name the new route families beside the existing ones. In Publication analytics, replace "Collection also requires the deployment to enable the Kansoku exporter." with a sentence that says counting views also requires it. Add a section "Collections" after Project associations. It states what a collection is and the at-most-one rule; which role on a collection gives what on its publications, and that erasure, ownership transfer and the `owned` filter are never inherited; the three membership rules with their permissions; that a summary's `collection.title` is null for a caller who cannot view the collection; the `collection` listing filter; the inherited role listing and why it is separate from `/roles/{role}`; that deleting a collection releases its publications; the publication activity kind `collection_changed` and the seven collection activity kinds `created`, `renamed`, `role_changed`, `owner_transferred`, `publication_added`, `publication_removed` and `deleted`; a problem table for the four new codes in the style of the Project associations table; and that collections produce no `hanmoto.v1` facts. Include one `curl` example that creates a collection and one that places a publication in it, in the style of the analytics example.

**The interface guide**, `docs/user/build-a-management-interface.md`. In "Sign in and discover capabilities", add `create_collection` beside `create_publication`. In "Load and page lists", add the `collection` filter and say the collection listings use the same page envelope. In the problem table, add `collection_id` to the first 400 row, `collection_unavailable` to the 404 row, and `collection_exists` and `collection_conflict` to the 409 row. Add a section "Build collection screens" before "Build the administrator area". It tells a console author, in this order: list collections with `GET /v1/collections` and its `relation` and `q` filters; enable actions from the detail's `capabilities` (`view`, `contribute`, `manage`, `delete`) as hints the server still checks; create with a client-chosen `col_` identifier and an `Idempotency-Key`, reusing the key on retry; build the role screens from the same shapes as the publication role screens, one listing per role, with capitalized roles in requests and lower-case roles in paths and responses; show a publication's collection from `summary.collection` and render a null `title` as an unnamed collection without failing; fill a collection's page with `GET /v1/publications?collection=…`; show inherited access on a publication's access screen from `GET /v1/publications/{publication}/collection/roles/{role}`, labelled as coming from the collection, and expect it to need `manage` on the publication; offer "move" and "remove" only with `manage` on the publication, and expect `permission_denied` when the caller cannot contribute to the target; warn before deleting that the publications stay and lose the shared access; and show the collection's activity, where `administrative: true` marks an administrator's act. Document the retryable 503 on an unresolved inherited page, 409 `collection_conflict` while deletion and membership compete, and exact same-key retries after self-removal. Clarify that issued content grants remain usable until expiry. In "Build the administrator area", add that an administrator sees every collection through the ordinary listing.

**The standalone runbook**, `docs/user/operate-standalone.md`. Add a section "Roll out the collection schema" after "Deployment administrators". It says: load the updated `config/publication.en` in En before deploying a Hanmoto build that serves collections; run `en-server check-schema` against the deployment's En database first and expect exit status 0, because the change adds an object type and a relation and extends six permissions; reload with `SIGHUP` or restart En; then deploy the server. State what the probe observed when the order is reversed, with the exact statuses and codes, and that publications keep working meanwhile. Explain the recovery jobs for pending membership, deletion and committed erasure unlinks. State that Hanmoto keeps a publication in at most one collection in its own database, that En does not enforce it, and that a second `collection` relationship written directly into En widens access to that publication without appearing anywhere in Hanmoto, so operators must not write one. Extend the sentence in "Prepare identity and storage" that lists what needs the updated schema, and the `just interface-test` sentence in Verify to name the collection journey. In "Count artifact deliveries in Kansoku", reword "Collection is disabled by default", "before enabling collection" and "To disable collection" to speak of analytics export.

**The Nagare runbook**, `docs/user/deploy-on-nagare.md`. After the paragraph that binds the En tenant key, add a short section "Update the En tenant schema". It says that where En is the platform's own, the tenant's schema is declared in the operator's context and changes when the platform is planned, that this restarts the En that gates every sign-in and is therefore a reviewed platform change made by the context's operator, and that it must be applied before the application review that deploys a collection build. Link mori://shinzui/nagare/okf/user-documentation/concepts/DOC-10 for the mechanism and do not restate its commands. For Labs, say that the operator repository mori://tan/tan-ng-labs holds the deployed copy at the project-relative path `contexts/en/hanmoto.en`, that it must be synchronized from `config/publication.en` in the same review, and that the release record should show the review identifier and that the hash of the live `tenant-hanmoto.en` equals the source file's, as [the 2026-11-28 record](../acceptance/2026-11-28-labs-events-release.md) does. Reword "To disable collection" in "Enable artifact analytics". This plan does not carry out the Labs rollout.

**The two guides.** In `docs/user/publish-and-revise.md`, add a paragraph to "Publish a review bundle" on publishing a new page into a collection with `--collection`. In `docs/user/share-a-publication.md`, add a paragraph that names the two ways to give signed-in people access, a role on the publication with `hanmoto roles grant` and a role on its collection, and links the Collections section of the API reference. Update the interface guide's line in `docs/user/README.md` to mention collections.

**The capability entry.** Allocate the handle with `okf id next docs/capabilities --profile docs/capabilities/profile.dhall CAP`; `CAP-9` was next on 2026-12-23. Create `docs/capabilities/share-roles-through-collections.md`, copying the frontmatter shape of `docs/capabilities/administer-publications.md`: `type: Capability`, a title "Share roles through collections", a one-sentence `description`, `capabilityId`, `tags`, `generated` with your harness and model, `provider: mori://shinzui/hanmoto`, `status: shipped`, `stability: experimental`, `since: unreleased`, `packages` naming `hanmoto-api`, `hanmoto-core`, `hanmoto-server` and `hanmoto-client`, an `interface` list holding `hanmoto collection`, `hanmoto roles` and the route templates from Context and Orientation, `requires` naming `CAP-2` (standalone authorization) and `CAP-6` (management from an interface), and three `evidence` entries of `kind: test`: `tests/acceptance/interface-workflows.py` for the journey with real providers, `hanmoto-server/test/EnAcceptance.hs` for the schema's inheritance against a real En, and `hanmoto-server/test/CliAcceptance.hs` for the commands. Write a short body and an Evidence list as the other entries do. Add the page to `docs/capabilities/index.md`, previewing with `okf index` if you let it write the file.

**Logs and checks.** Update the `timestamp` field of each changed page that has one. Add a log entry to each bundle with `okf log add`, previewing first, and run `just docs-check`. The repository's `README.md` has no feature list of its own; it points at the capability catalog, so it needs no change.

**Hand-off to consumers.** Change no other repository. In Outcomes & Retrospective, record the Hanmoto commit whose `docs/openapi.json` carries the collection operations, after confirming `just openapi-check` shows no difference at that commit. List the twelve operation identifiers: `listCollections`, `createCollection`, `getCollection`, `renameCollection`, `deleteCollection`, `listCollectionRoles`, `setCollectionRole`, `transferCollectionOwner`, `listCollectionActivity`, `setPublicationCollection`, `clearPublicationCollection` and `listInheritedPublicationRoles`, and the changed shapes of `createPublication` and `listPublications`. State that mori://shinzui/hanmoto-ts-client must copy `docs/openapi.json` from a pushed Hanmoto commit, update its pin and regenerate, that the same regeneration also brings in `setPublicationAnalytics` and `getRevisionThumbnail`, which its current pin lacks, and that mori://shinzui/hanmoto-ui must then vendor the rebuilt client and add the twelve new operations, the `collection` filter and the `collection` field to its fake Hanmoto. State that a deployment authorized by mori://shinzui/kikan-en would need its own improvement request there, because its `hanmoto_publication` model has no collection. Finally, read the collection ADR beside what the journey observed, and amend it in the same change only if they differ.


## Concrete Steps

Run everything from the repository root inside the development shell (`nix develop`). Start by confirming the prerequisites exist. The first command must print no difference, the second must print twelve lines, one for each of the first twelve rows of the route table in Context and Orientation, and the help commands must list the subcommands this plan uses. The last two rows of that table change `listPublications` and `createPublication`, whose paths do not contain the word.

```bash
just openapi-check
python3 - <<'PY'
import json
paths = json.load(open("docs/openapi.json"))["paths"]
for path, methods in sorted(paths.items()):
    if "collection" in path:
        for method, operation in methods.items():
            print(method.upper(), path, operation.get("operationId"))
PY
grep -n "object collection" config/publication.en
cabal run -v0 exe:hanmoto -- collection --help
cabal run -v0 exe:hanmoto -- roles --help
cabal run -v0 exe:hanmoto -- help collections
```

If the Python command prints nothing, or `grep` finds no line, the earlier plans are not finished: stop and check the Exec-Plan Registry in the MasterPlan.

Point the stack at provider builds made from the Shomei and En checkouts, as `docs/user/operate-standalone.md` describes, and note the commits. En has no release tags, so its commit is the version. Compare it with the one plan 35 recorded and use that commit, or a later one, noting the difference.

```bash
export SHOMEI_SERVER=/path/to/shomei-server SHOMEI_ADMIN=/path/to/shomei-admin
export EN_SERVER=/path/to/en-server EN_MIGRATE=/path/to/en-migrate
git -C /path/to/en rev-parse HEAD
git -C /path/to/shomei rev-parse HEAD
```

After the M1 edits, validate the workspace and run the journeys. Run `just share-test` as well, because it uses the same stack fixture that gained the `schema_path` keyword.

```bash
just api-validate
just share-test
just repository-publish-test
just interface-test
just interface-test
```

The runner's final line is changed by this plan, and a passing run ends like this:

```text
Schema-order probe: create 503 authorization_unavailable, list 503 authorization_unavailable, detail 404 collection_unavailable
Person, administrator and collection Hurl journeys passed. Collection CLI leg and schema-order probe passed. Chromium passed.
```

Match each result to the EP-36 handler contract. Investigate deviations before documenting the observed behavior.

For M2, allocate the capability handle, preview and then write the log entries, and validate.

```bash
okf id next docs/capabilities --profile docs/capabilities/profile.dhall CAP
okf log add docs/user --kind Documentation -m "Documented collections for interface builders and operators." --preview
okf log add docs/capabilities --kind Documentation -m "Added the collections capability." --preview
just docs-check
```

Run each `okf log add` again without `--preview` once the proposed diff is right. `just docs-check` prints one validation summary per bundle and exits 0.


## Validation and Acceptance

M1 is accepted when `just interface-test` exits 0 twice in a row with the final line above, and `just api-validate`, `just share-test` and `just repository-publish-test` pass. Require the saved-state assertions above, including unchanged keys across failed retries. The run must be shown to detect a failure. Temporarily delete the request that grants the collaborator `Viewer` on the first collection from `tests/api/journeys/collections.hurl` and run again: the journey must fail at the viewer listing that expects the collaborator among the holders, and the printed failure must contain no token. Restore the request. Check for literal bearer values in all Hurl checks, including the new journey. The only allowed literal is the existing dummy value on the malformed-body request in `tests/api/perimeter.hurl`. This command should print no paths. Review any match without printing credential values.

```bash
python3 - <<'PY'
from pathlib import Path
import re

matches = []
for path in Path("tests/api").rglob("*.hurl"):
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if path == Path("tests/api/perimeter.hurl") and line == "Authorization: Bearer perimeter-fixture":
            continue
        if re.search(r"\bBearer\s+[A-Za-z0-9._~+/-]", line, re.I):
            matches.append(f"{path}:{number}")
if matches:
    raise SystemExit("\n".join(matches))
PY
```

The journey itself is the behavioral acceptance of the MasterPlan's scenario. A reader of a passing run can rely on these observations, each of which is an assertion in it: a person with only a collection role lists and opens a member publication and is refused a retitle with 403 `permission_denied`; the same person gets 403 on the next request after the publication leaves the collection; a team named as the collection's Viewer gives its member the same access; an agent's page published with `--collection` is owned by its accountable person and readable by the team at once; a collection manager's archive is recorded with `administrative: false` and an administrator's with `true`; a collection's owner gets 403 when erasing a member publication; a move ends the old collection's access; a deleted collection answers 404 `collection_unavailable` while its former publication stays active with `summary.collection` null; and a Viewer granted from the CLI opens the publisher's original link and is denied after `hanmoto roles revoke`.

M2 is accepted when `just docs-check` exits 0 and these read-through checks hold. `grep -rn "identifies the collection" docs/user` prints nothing. `grep -rn -i "collection" docs/user/operate-standalone.md docs/user/deploy-on-nagare.md` shows the word only for the new object. Every route and field named in the two rewritten pages appears in `docs/openapi.json`. The reversed-order paragraph in the runbook quotes the status and code the probe printed. The capability page's three `resource` paths exist. `just openapi-check` and `just cli-help-test` still pass, which shows the documents were written against the shipped contract and help. Outcomes & Retrospective holds the provider commits and the hand-off note.

One further check is useful and optional. Ask someone who has not read the earlier plans to write, from `docs/user/build-a-management-interface.md` alone, the four requests that create a collection, grant a Viewer, place a publication and list inherited viewers, and run them with `curl` against a local stack. A wrong request means the guide is unclear, not the reader.


## Idempotence and Recovery

Every run of `just interface-test` creates its own PostgreSQL cluster, ports, people, team, identifiers and `journey_key`, and removes its temporary directories when it exits, so it can be repeated at will and leaves nothing behind. The processes are registered on a Python `ExitStack` and stopped by it. If a run is interrupted and a process survives, find it with `lsof -i tcp:PORT` using a port from the failure output, confirm it belongs to the run, and stop it with `kill <pid>`. Do not use `pkill` or `killall`.

A failing Hurl step prints the request and the assertion that failed. Fix the cause and run `just interface-test` again; there is no state to clean first. To read the composed requests without running them, use `hurl-workbench --workspace hurl-workbench.dhall render workflow collection-journey`. The journey cannot be replayed against a stack it has already used, because it deletes one of its collections and the idempotency keys are spent; a replay needs fresh `collection_a`, `collection_b`, `collection_page` and `journey_key`, which every run of the runner generates.

The document edits are ordinary text edits and can be redone. `okf id next` only reports a handle; if another change took `CAP-9` first, run it again and use what it prints. `okf log add --preview` writes nothing. If `just docs-check` reports a missing log entry or index line, add it and run the check again. Nothing in this plan touches a deployed service, a database outside the temporary cluster, or another repository.


## Interfaces and Dependencies

This plan begins only when all four earlier children are Complete in the Exec-Plan Registry of [docs/masterplans/7-group-publications-into-collections-that-share-permissions.md](../masterplans/7-group-publications-into-collections-that-share-permissions.md). Its hard dependencies are [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md) and [docs/plans/38-manage-collections-and-roles-from-the-hanmoto-cli.md](38-manage-collections-and-roles-from-the-hanmoto-cli.md), which in turn need the other two. It consumes, and does not define, the routes and JSON shapes in `hanmoto-api` as published in `docs/openapi.json`, the schema `config/publication.en`, the `hanmoto` command tree, and the test files `hanmoto-server/test/EnAcceptance.hs` and `hanmoto-server/test/CliAcceptance.hs` that the capability entry cites as evidence.

It defines the following, all new: the Hurl fragment `tests/api/journeys/collections.hurl`; the workspace parameters `collection_a`, `collection_b`, `collection_page`, `curator_subject`, `team_principal`, `curator_token` and `teammate_token`, and the workflow and `Mutating` recipe `collection-journey`, in `hurl-workbench.dhall`; the keyword argument `schema_path` of `start_stack` in `tests/acceptance/standalone_stack.py`, whose default keeps every existing caller unchanged; the collection journey, CLI leg and schema-order probe in `tests/acceptance/interface-workflows.py`; the page `docs/capabilities/share-roles-through-collections.md`; and the sections "Collections" in `docs/user/publication-api.md`, "Build collection screens" in `docs/user/build-a-management-interface.md`, "Roll out the collection schema" in `docs/user/operate-standalone.md` and "Update the En tenant schema" in `docs/user/deploy-on-nagare.md`. The `just interface-test` recipe keeps its name and its commands.

External tools are those the development shell already provides: `hurl` and `hurl-workbench` (mori://shinzui/hurl-workbench), `okf`, Python 3, PostgreSQL's `initdb` and `pg_ctl`, and Playwright 1.65.1 as the recipe installs it. The provider binaries `shomei-server` and `shomei-admin` come from mori://shinzui/shomei, and `en-server` and `en-migrate` from mori://shinzui/en at the commits recorded in Outcomes & Retrospective. The completed MasterPlan gate this plan satisfies is the live journey: with real Shomei and En, the scenario in the MasterPlan's Vision & Scope passes through the API and through the CLI.

Revision 2026-12-25 — Matched the live checks to shared storage, CLI failure handling and the previous schema, and required worktree recovery evidence.
