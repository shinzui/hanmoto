---
id: 14
slug: publish-the-interface-developer-guide-and-prove-user-and-administrator-workflows
title: "Publish the interface developer guide and prove user and administrator workflows"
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
      at: 2026-11-27T14:56:56Z
      mode: "implement"
      note: "Implement disposable interface journeys, browser and deployment acceptance, and the UI integration guide."
---

# Publish the interface developer guide and prove user and administrator workflows

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

The earlier plans of this initiative add routes for listing, inspecting and managing publications, and for administering them. Each plan proves its own routes with in-process tests and local Hurl runs. Nobody has yet shown that a browser user interface can complete a real task against them. That means signing in with a real Shomei token, being authorized by a real En instance, calling the API from a different web origin, uploading files and reading the results.

After this plan, three things exist. The first is one command, `just interface-test`. It starts a disposable Hanmoto stack with real Shomei, En and PostgreSQL, then walks two journeys as Hurl workflows. A person creates, publishes, lists, inspects, labels, shares, delegates roles, reads activity, archives and restores a publication. An administrator lists every publication in the deployment, opens one owned by someone else, views its content, transfers its ownership, revokes its share link and erases it. The same command then drives Chromium from a page on an allowed origin and shows that the page can call the API and upload through it, while a page on another origin cannot.

The second is a developer guide for UI authors in `docs/user/`. It explains authentication, sessions and capabilities, pagination, idempotency, error codes, preconditions, uploads, viewing and the administrator model. A UI author can build against Hanmoto from that guide and `docs/openapi.json` alone.

The third is a Nagare deployment setting for the UI's origin, so a deployed Hanmoto can serve a deployed UI.


## Progress

- [x] M1: `just interface-test` starts a disposable standalone stack with real Shomei, En and PostgreSQL and a configured allowed origin, then passes the Hurl `person-journey` recipe, including a two-page walk of the publication listing.
- [x] M2: The same run passes the Hurl `administrator-journey` recipe, shows administrative entries in the activity feed, and passes the Chromium browser-boundary check for an allowed and a disallowed origin.
- [x] M3: The interface developer guide, the updated API reference and two capability pages pass `just docs-check`. The Nagare configuration renders the allowed origins and passes `just deployment-render-test`. Labs deployment evidence is recorded only if an operator authorizes that run.


## Surprises & Discoveries

- The development shell ships Hurl Workbench 0.1.0.0. Its workspace schema omits `Generated` and `fileRootParameter`. The Python runner generates the TypeIDs and keys and the released CLI reads checked-in fixtures relative to the workspace. [FRIC-17](../friction-log/17-released-hurl-workbench-lacks-generated-bindings-and-suite-file-roots.md)
- A draft the owner can access serves a readable `404 publication_unavailable` from `/current` before it has a revision. The Chromium fixture exercises that application response from the allowed origin.
- The OpenAPI contract requires keys for the state-changing routes that declare `Idempotency-Key`. Share revocation and view-grant issuance have no key header. The guide follows the wire contract and describes the distinction.


## Decision Log

- Decision: Drive the journeys as hurl-workbench workflows started by a Python runner. The runner reuses the stack-boot code of `tests/acceptance/standalone-management.py` and does not replace it.
  Rationale: The Hurl standard (mori://shinzui/haskell-jitsurei/docs/api-hurl-integration-testing) owns live-wire acceptance and asks for a runner that targets an already-running server. The existing Python runner already knows how to start Shomei, En, PostgreSQL and Hanmoto and mint real person, machine and delegated tokens. Reusing it keeps one provisioning path.
  Date: 2026-11-27.

- Decision: The browser check uploads through the proxied route `PUT /v1/publications/{publication}/uploads/{upload}/{digest}`. It does not use signed bucket URLs.
  Rationale: The MasterPlan decided on 2026-11-27 that browsers upload through the API because Hanmoto does not control the CORS policy of the Nagare-provisioned bucket. The standalone stack uses filesystem storage, which offers no direct uploads.
  Date: 2026-11-27.

- Decision: A labs intranet run is optional. It happens only when an operator supplies credentials and authorizes it.
  Rationale: Running against the shared intranet deployment changes shared state and needs the owner's passkey session for person flows, as recorded in `docs/acceptance/2026-11-26-labs-intranet-deployment.md`. The disposable stack is the required acceptance.
  Date: 2026-11-27.


- Decision: Use the pinned Hurl Workbench release for both journeys.
  Rationale: Explicit bindings from Python and workspace-root fixture paths work across existing development shells. The pinned CLI can enforce the mutating-recipe gate, validate fragments and keep secrets in runtime files.
  Date: 2026-11-27.

## Outcomes & Retrospective

Two consecutive runs of `just interface-test` passed against disposable PostgreSQL, Shomei at `4d41e8c213f70cd4aa3790cf57fe8b3d18d3b2e1`, and En at `001c2014baaaae172cb1dac7cad842aa8c23307f`. The person journey replayed create, uploaded two files, paged across three publications and exercised revision, role, label, share and activity operations. The administrator journey exercised inherited authorization, ownership transfer, revocation, audit and erasure. The runner separately retrieved authored bytes through the gateway using an inherited grant. Chromium driven by Playwright 1.65.1 made an authenticated cross-origin upload and read the 404 problem. It rejected the same authenticated session request on the foreign origin.

With an empty allowlist the browser failed at its first allowed-page session fetch. With only a direct publication manager role the test could open the target and then failed its session assertion for `administer`. The acceptance runner remained unmodified by both negative checks.

`just share-test`, `just docs-check`, `just openapi-check`, `just api-validate`, and `just test` passed. `just deployment-render-test` passed with Nagare 0.30.0 both with the setting absent and with two configured HTTPS origins. The management interface guide and the capability entries record the supported paths and evidence.

Labs run not authorized.


## Context and Orientation

Hanmoto is the publication service in this repository. Someone publishes an HTML file or directory as a "publication". Each publish creates an immutable "revision". A "current" pointer chooses which revision readers see by default, and the publication can then be shared. Six Cabal packages hold the code. `hanmoto-api` holds the HTTP contract as Servant route types. `hanmoto-server` holds the handlers and executables. `hanmoto-client` holds the typed client and the `hanmoto` CLI. `hanmoto-core` holds the domain and storage. `hanmoto-migrations` holds the PostgreSQL migrations. `hanmoto-workers` holds background work. The management API is mounted under `/v1/publications` in `hanmoto-api/src/Hanmoto/Api.hs`.

Three external services take part. Shomei (mori://shinzui/shomei) is the identity provider. It issues bearer access tokens to people (interactive sessions) and to service accounts (machine and delegated sessions). Hanmoto checks every token by calling Shomei's introspection endpoint. En (mori://shinzui/en) is the authorization service. It stores relationships such as "person X is `owner` of `publication:pub_…`" and answers permission checks and lookups against the schema in `config/publication.en`. PostgreSQL stores Hanmoto's event history and projections. Under [ADR 005](../adr/005-gate-management-on-publication-authority.md), every Hanmoto permission is decided by En. Hanmoto never decides on its own that a caller may act.

This plan is the last child of the MasterPlan [docs/masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md](../masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md). It requires these five plans to be Complete. Check their status in the MasterPlan's Exec-Plan Registry before starting.

- [EP-9](9-conform-the-management-api-to-the-fleet-http-standards.md) makes every error an RFC 9457 problem document served as `application/problem+json`. It adds the CORS middleware driven by the setting `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS` and creates the Hurl workspace with its per-family fragments in `tests/api/`. CORS stands for Cross-Origin Resource Sharing: the browser rule under which a page on one origin may read responses from another origin only if the server answers with `Access-Control-Allow-Origin` naming that page's origin.
- [EP-10](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) adds `GET /v1/session`, which describes the caller and their deployment-wide `capabilities`. It also makes the publication list a Relay connection with `status`, `relation` and `q` filters, adds per-publication `capabilities` on the publication detail (`PublicationDetail`), and makes the revision history a Relay connection.
- [EP-11](11-list-collaborators-share-links-and-labels.md) adds paginated `/roles/{role}` (one role per page walk), `/shares` and `/labels` listings under `/v1/publications/{publication}`.
- [EP-12](12-record-and-serve-publication-activity.md) adds the paginated `/v1/publications/{publication}/activity` feed.
- [EP-13](13-administer-every-publication-through-an-inherited-en-policy.md) adds the `administrator` relation on `publication_policy:hanmoto` in En. That relation is inherited by every publication permission except `can_publish` and `can_redeem`. EP-13 also adds `GET /v1/admin/publications` and `GET /v1/admin/administrators`, the `administer` session capability, and administrative activity entries, including `view_granted` for content an administrator opens.

A "Relay connection" is the paginated response shape the fleet uses, defined by mori://shinzui/haskell-jitsurei/docs/api-relay-pagination. A request passes `first` and optionally `after`, or `last` and optionally `before`. The response holds `edges`, each with a `node` and a `cursor`, and a `pageInfo` with `hasNextPage`, `hasPreviousPage`, `startCursor` and `endCursor`. Cursors are opaque strings that a client stores and sends back, never parses. A malformed cursor or page size is answered with a 400 `RelayPageError` body, not a problem document.

The exact route shapes come from the code of those five plans, not from this plan. Before writing any request, regenerate and read the contract.

```bash
cd /Users/shinzui/Keikaku/bokuno/hanmoto
just openapi-check
python3 -c 'import json; d=json.load(open("docs/openapi.json")); print("\n".join(sorted(d["paths"])))'
```

If a route this plan names does not appear, or has a different name, the owning child plan changed it. Use the name in `docs/openapi.json`, then record the difference in Surprises & Discoveries.

The existing live acceptance runner is `tests/acceptance/standalone-management.py`. It creates a temporary PostgreSQL cluster with `initdb` and `pg_ctl`, plus databases `hanmoto`, `en` and `shomei`. It runs `hanmoto-migrate up` and `en-migrate up`, then boots Shomei, En, `hanmoto-server` and `hanmoto-gateway` on free loopback ports. It seeds En relationships through `POST /v1/relationships` with En's read-write key. It creates a Shomei person with `shomei-admin users create`, logs in through `POST /v1/auth/login`, and mints machine and delegated tokens through `/oauth/token`. Every process is registered on a `contextlib.ExitStack`, so the stack stops and the temporary directory is removed when the run ends, even on failure. The runner reads provider binaries from `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER` and `EN_MIGRATE`, and Hanmoto binaries from `HANMOTO_SERVER`, `HANMOTO_GATEWAY`, `HANMOTO_MIGRATE` and `HANMOTO_CLI`. The `share-test` recipe in `justfile` exports the Hanmoto ones. `docs/user/operate-standalone.md` explains which provider builds to use. `tests/acceptance/guest-browser.mjs` shows the Chromium pattern: it imports Playwright from `HANMOTO_PLAYWRIGHT_MODULE`, launches with `--host-resolver-rules`, asserts on the page, and redacts bearer secrets from any error it prints. The `browser-isolation-test` recipe shows how the repository installs Playwright 1.65.1 into `.dev/hanmoto-browser`.

The Hurl workspace is `hurl-workbench.dhall` at the repository root. `hurl-workbench` (mori://shinzui/hurl-workbench) composes Hurl files ("fragments") into named "workflows". Within one workflow, captures from earlier requests are available to later ones. A "recipe" is a workflow with a safety class (`ReadOnly` or `Mutating`), and a "suite" is a list of runs. Parameters can be `Plain`, `Secret` (bound at run time with `--secret-env NAME=ENV` or `--secrets-file`, never committed), or `Generated`, using the generators `Uuid4`, `Uuid7`, `TypeId { prefix }`, `Rfc3339Now` and `RandomAlphanumeric`. A `Mutating` recipe runs only with `--allow-mutating`. A suite may name a `fileRootParameter` so Hurl can read request bodies from files. The schema is under `schema/` in the hurl-workbench source. Find it with `mori registry show shinzui/hurl-workbench --full`.

User documentation lives in two OKF bundles. OKF is the Open Knowledge Format, Markdown with typed frontmatter validated against a profile. `docs/user/` uses the `documentation.userDocumentation` profile (`docs/user/profile.dhall`) with `DOC-N` handles (`DOC-1` to `DOC-6` are taken). `docs/capabilities/` uses the `coordination.capabilities` profile with `CAP-N` handles (`CAP-1` to `CAP-5` are taken). Each bundle has an `index.md` listing its pages by type and a `log.md` that must gain an entry whenever a page changes. `just docs-check` validates both bundles strictly, including the logs.

Deployment to Nagare (mori://shinzui/nagare) is declared in `nagare/Config.hs`. Its header lists the `HANMOTO_NAGARE_*` planning settings, and `apiEnv` lists the literal environment of the `hanmoto` workload. `tests/deployment/render.py`, run by `just deployment-render-test`, renders that configuration and checks it against each executable's `--deployment-contract-json`. `docs/user/deploy-on-nagare.md` is the operator runbook.

Relevant ADRs are as follows. [ADR 005](../adr/005-gate-management-on-publication-authority.md) makes En the only decision point, and EP-13 amends it for administrators. The journeys must show an administrator acting only through En-granted permissions. [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) says view grants load one revision on the isolated content origin. The administrator journey requests one and the guide explains it. [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) says a share link's token is shown once and only its digest is stored. The guide must tell UI authors to display the URL at creation and never expect to read it again. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) explains why signed uploads target a platform bucket. That is the background for the proxied-upload decision. Any ADRs that EP-9 to EP-13 created for problem details, CORS, the catalog and the administrator policy are listed in `docs/adr/`. Read those by filename before writing the guide, so it matches them.


## Plan of Work

The work has three milestones. M1 builds the harness and proves the person's journey. M2 adds the administrator and the browser. M3 writes the documentation and the deployment setting. M1 and M2 change only test assets and the `justfile`. If a journey fails because a route misbehaves, fix the route in the owning code with a test, and record the defect in Surprises & Discoveries with the owning child plan's path. Do not weaken the assertion.


### Milestone 1: disposable stack and the person's journey

First, move the reusable parts of `tests/acceptance/standalone-management.py` into a new module, `tests/acceptance/standalone_stack.py`. That covers the `run`, `port`, `request`, `boot`, `stop`, `oracle`, `service_account`, `en_object`, `en_tuple` and `origin` helpers, and the body of `exercise` that starts PostgreSQL, Shomei, En, the server and the gateway. Expose it as a function that takes the `ExitStack`, the temporary directory and extra server environment, and returns a small record. The record holds the ports, the En key, the Shomei admin callable, the Hanmoto database connection string, and an `add_person(email)` helper that creates a Shomei user and returns its access token and subject. Keep `standalone-management.py` importing that module, and confirm that `just share-test` still passes unchanged. That check is the guard that the refactor preserved behavior.

Then add the runner `tests/acceptance/interface-workflows.py`. It boots the stack with one extra server setting, `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`, set to the loopback origin of the UI page that M2 serves (`http://127.0.0.1:<ui_port>`, with the port picked by `port()`). Use exactly the origin format the EP-9 setting parser accepts in `hanmoto-server/app/Standalone.hs`. The runner creates three Shomei people: `owner`, `collaborator` and (for M2) `administrator`. In En it makes `owner` and `collaborator` `member`s of `publication_policy:hanmoto`, and makes `owner` a `creator`. It writes every token into a secrets file inside the temporary directory, created with mode `0600`, in the format `--secrets-file` expects, and the file disappears with the directory. It then runs the following, with `fixtures` being a temporary directory holding the files to upload.

```bash
hurl-workbench --workspace hurl-workbench.dhall test recipe person-journey \
  --variable base_url=http://127.0.0.1:<server_port> \
  --variable file_root=<fixtures> \
  --variable collaborator_subject=<collaborator sub> \
  --secrets-file <secrets file> --allow-mutating
```

The runner writes `index.html` and `style.css` into that fixtures directory and passes their SHA-256 digests and sizes as plain variables. The digest in the upload route must match the file.

Write the journey as fragments under `tests/api/journeys/`, one file per step group, so a failure names its step. Register them in `hurl-workbench.dhall` as fragments, a `person-journey` workflow and a `Mutating` recipe. Declare the parameters there: `base_url` as Plain, `owner_token` and `collaborator_token` as Secret, `publication_id` as `Generated (TypeId { prefix = "pub" })` (the create route takes a client-chosen `pub_…` TypeID in its path), and idempotency keys as `Generated Uuid7`. Reuse EP-9 to EP-13's per-family fragments in `tests/api/` only where they already assert the needed request. Do not edit their assertions to suit the journey. Add a suite `interface` naming `file_root` as its `fileRootParameter`.

The person's journey asserts each of the following, in order.

`GET /v1/session` returns the owner's `subject`, `kind` "person", and `capabilities` containing `create_publication`.

`PUT /v1/publications/{{publication_id}}` with an `Idempotency-Key` creates the publication. Repeating the request with the same key returns the same result, which proves idempotency.

`POST …/uploads` with the two-file manifest returns an `uploadId` and lists both digests in `missing`.

Two `PUT …/uploads/{{upload_id}}/{{digest}}` requests send `file,index.html;` and `file,style.css;` as `application/octet-stream`, and each returns `staged: true`.

`POST …/publish` returns `sequence` 1 and a `viewerUrl`.

The journey creates two more publications so the owner can see three, then walks the list. `GET /v1/publications?first=2` returns two edges with `hasNextPage` true. The journey captures `endCursor`, and the follow-up `?first=2&after={{cursor}}` returns one edge with `hasNextPage` false and no publication repeated. `?q=` with part of one title returns only that publication, and `?relation=owned` returns all three.

`GET /v1/publications/{{publication_id}}` returns a `capabilities` list that includes `manage`, `erase` and `share_external`.

A second publish yields sequence 2, and `GET …/revisions?first=1` returns sequence 2 first.

`PUT …/labels/reviewed` points the label at revision 1, and `GET …/labels` lists it.

`POST …/shares` with `{"audience": "External"}` returns a share URL. `GET …/shares` lists the share's ID, audience and expiry, and the response contains neither the URL's token nor any digest. Assert that with a `jsonpath` that does not exist, and a body check that does not contain the captured token.

`PUT …/roles` makes the collaborator an `Editor`. `GET …/roles/editor` lists the collaborator's subject. The collaborator's own `GET` of the publication detail shows `publish` but not `manage`.

`GET …/activity?first=10` lists, newest first, entries for the label, the share, the role change and both publishes. Use the kind names EP-12 defined; read them from the schema in `docs/openapi.json`.

`POST …/archive` removes the publication from the owner's default list (`status` active). `?status=archived` shows it. `POST …/restore` brings it back.

Finally, an unauthenticated `GET /v1/session` returns 401 with `Content-Type: application/problem+json` and `code` `invalid_credentials`.

The runner exits 0 and prints one summary line. Add a `justfile` recipe `interface-test` beside `share-test` that builds the four Hanmoto executables, exports their paths, and runs `python3 tests/acceptance/interface-workflows.py`. Acceptance for M1 is `just interface-test` passing with the person journey, plus `just share-test` still passing.


### Milestone 2: administrator journey and browser boundary

Extend the runner to make the `administrator` person a `member` of `publication_policy:hanmoto` and to write the En tuple `publication_policy:hanmoto#administrator@person:<administrator sub>`. The administrator gets no role on any publication. Every permission the journey exercises must come through the inherited policy relation EP-13 added. Before the administrator journey, the runner runs a short setup workflow as the owner. It creates and publishes a publication `pub_admin_target` (a Generated TypeID), creates an external share on it, and archives a second publication. Those IDs pass into the administrator journey through Hurl captures, or as runner-generated variables if they cross workflows.

Register an `administrator-journey` workflow and `Mutating` recipe with `administrator_token` and `owner_token` as Secrets. It asserts each of the following.

`GET /v1/session` for the administrator lists `administer` in `capabilities`, and the owner's session does not.

The owner's `GET /v1/admin/publications` returns 403 `permission_denied`.

The administrator's `GET /v1/admin/publications?first=50` includes both the active and the archived publication, with each one's `owner`. `GET /v1/admin/administrators` lists the administrator's subject.

The administrator's `GET /v1/publications/{{target}}` returns 200. Its `capabilities` include `manage` and `erase` but not `publish`, and a `POST …/uploads` by the administrator returns 403. This shows the exclusion of `can_publish`.

The administrator's `POST …/revisions/{{revision}}/view-grant` returns a grant URL on the content domain. The runner (not Hurl, because the Host header and redirect need the gateway port) loads it through the gateway exactly as `standalone-management.py` does and finds the authored text.

`PUT …/owner` with `{"owner": "<collaborator subject>"}` succeeds. Afterwards the owner's detail no longer lists `erase`, and the collaborator's does.

`DELETE …/shares/{{share}}` by the administrator revokes the owner's share, and redeeming its URL then returns 404.

`GET …/activity` shows the view grant, the transfer and the revocation, each marked administrative, using the field EP-13 added. Entries written by the owner are not marked.

`DELETE /v1/publications/{{target}}` with an `Idempotency-Key` erases it. `GET /v1/admin/publications` then shows it with status `erased` and no title or description, as erasure removes descriptive rows under [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md).

Then add `tests/acceptance/interface-browser.mjs`, which follows the structure of `guest-browser.mjs`. The runner passes it JSON on standard input containing the server port, the UI port, a second "foreign" port, the owner token and a fresh publication ID. The script starts two plain HTTP servers on 127.0.0.1. The allowed origin is the UI port, which matches `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`. The foreign origin is the second port, which is not listed. Each serves one blank HTML page. On the allowed page, `page.evaluate` receives the token as an argument, so the token never appears in a URL. In the page the script runs `fetch` against `/v1/session` with `Authorization: Bearer …`. It then runs the create, prepare, proxied `PUT` upload (a `Blob` body with `Content-Type: application/octet-stream`) and publish sequence with `Idempotency-Key` headers, and reads a deliberately missing publication to confirm a 404 problem document is readable, including its `code`. This forces real CORS preflight requests for the `Authorization`, `Idempotency-Key` and `Content-Type` headers. On the foreign page the same `GET /v1/session` must reject with a `TypeError`, which is how a browser reports a CORS refusal. The script redacts tokens in any printed error, as `guest-browser.mjs` does. Run it from the runner when `HANMOTO_PLAYWRIGHT_MODULE` is set, and give `interface-test` the same Playwright install lines as `browser-isolation-test`, so `just interface-test` always includes the browser check.

Acceptance for M2 is `just interface-test` passing both journeys and the browser check, and failing if the CORS allowlist is emptied. Try that once by editing the runner locally, then revert.


### Milestone 3: developer guide, references and deployment

Create a Guide page, `docs/user/build-a-management-interface.md`. Allocate its handle with `okf id next docs/user --profile docs/user/profile.dhall DOC` (it printed `DOC-7` when this plan was written; use whatever it prints). Copy the frontmatter shape of `docs/user/share-a-publication.md`: `type`, `title`, `description`, `docId`, `tags` and `generated` with your harness and model. Write it as prose for a UI author. It covers the following.

Signing in is Shomei's job. The UI obtains an access token through Shomei's browser flow and sends it as `Authorization: Bearer`. Hanmoto introspects the token on every request, so a revoked token stops working immediately. Agents use machine or delegated tokens instead.

Start with `GET /v1/session`. Use `capabilities` to decide what to show, such as the "New publication" button for `create_publication` and the administration area for `administer`. Ignore capability names you do not know.

Use the detail's per-publication `capabilities` to enable actions. Treat them as hints only: the server still checks every request, and a 403 `permission_denied` can still happen if a role changed meanwhile.

The guide shows how to page any list with `first` and `after`, and backward with `last` and `before`. It says to keep cursors opaque, to restart from the first page if a filter changes, and that a 400 on a list carries a `RelayPageError` whose `code` is one of the five relay codes.

Every mutation needs an `Idempotency-Key` of 1 to 256 characters. Generate one per user intent and reuse it on retry, so a lost response never repeats an action.

Errors are `application/problem+json`. Branch on `code`, never on `title` or `detail`. Retry only when `retryable` is true. The guide includes a table of the codes a UI meets, taken from the problem catalog EP-9 created in `hanmoto-api/src/Hanmoto/Api/Result.hs`.

Optimistic concurrency works through `expectedCurrent`. A 409 `current_conflict` returns `actualCurrent`, so the UI can show "someone published meanwhile" and offer to reload.

Uploading a revision takes four steps: prepare a manifest, proxy-upload each digest listed in `missing` (skip any already present), publish with the `uploadId`, then read `externalFollowCount` to warn the user how many external follow-current links will start showing the new revision.

To view content, open the `viewerUrl` or request a view grant. Content loads on a separate content origin in a sandboxed frame, so the UI must not try to script it.

A share link's URL is shown once at creation and cannot be read again.

On the administrator model, operators grant administrators in En. Administrators see and manage every publication and can open content, but cannot publish into someone else's publication. Their acts are labelled administrative in activity.

Finally, a UI on another origin must be listed in `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`.

Link the guide to `docs/openapi.json` as the exact contract. Add it to `docs/user/index.md` under Guide. Update `docs/user/publication-api.md` (DOC-3) so its Management section names the new route families and links the guide, and update `docs/user/README.md` if it lists pages. Record the changes, previewing first.

```bash
cd /Users/shinzui/Keikaku/bokuno/hanmoto
okf log add docs/user --kind Documentation -m "Add the management interface guide and describe the session, listing, activity and administration routes." --preview
okf log add docs/user --kind Documentation -m "Add the management interface guide and describe the session, listing, activity and administration routes."
```

First check `docs/capabilities/` for pages that EP-9 to EP-13 may already have added. If none exist, add two Capability pages, allocating each handle with `okf id next docs/capabilities --profile docs/capabilities/profile.dhall CAP` (`CAP-6` was next when this plan was written). The first is `manage-publications-from-an-interface.md`, covering the session, filtered listings, capabilities, collaborator, share, label and activity reads, and CORS. The second is `administer-publications.md`, covering the administrator policy and deployment-wide listings. Copy the frontmatter shape of `docs/capabilities/share-revisions-with-guests.md`: `provider: mori://shinzui/hanmoto`, `status: shipped`, `stability: experimental`, `packages`, an `interface` list of route templates, `requires: [CAP-2]`, and `evidence` entries pointing at `tests/acceptance/interface-workflows.py` and `tests/acceptance/interface-browser.mjs`, each with what it proves. Add both pages to `docs/capabilities/index.md` and add a `docs/capabilities/log.md` entry the same way.

For deployment, add an optional planning setting `HANMOTO_NAGARE_UI_ORIGINS` to the header comment of `nagare/Config.hs`. It is a comma-separated list of HTTPS origins with an empty default. When it is set, add `("HANMOTO_MANAGEMENT_ALLOWED_ORIGINS", value)` to `apiEnv`, and when it is unset, omit the variable, which keeps CORS off. Document the setting in the application step of `docs/user/deploy-on-nagare.md` and in the Configure section of `docs/user/operate-standalone.md`, then add the matching log entry. `just deployment-render-test` must pass with and without the setting.

Only if an operator supplies credentials and says to proceed, re-deploy the labs intranet with the UI origin set. Then run the person journey against it with the operator's own token, using `--variable base_url=https://<viewer host>`, and record the result. Do not run the administrator journey there unless the operator also grants an administrator tuple for that purpose. Record the run in a new `docs/acceptance/<date>-interface-workflows.md`, modelled on `docs/acceptance/2026-11-26-labs-intranet-deployment.md`. It records the versions, what passed and what was skipped, and never includes tokens, share URLs or view-grant URLs. Without authorization, write "labs run not authorized" in Outcomes & Retrospective and leave it there.


## Concrete Steps

Run everything from the repository root, `/Users/shinzui/Keikaku/bokuno/hanmoto`, inside the development shell (`nix develop`). Provider binaries come from builds described in `docs/user/operate-standalone.md`.

```bash
export SHOMEI_SERVER=/path/to/shomei-server SHOMEI_ADMIN=/path/to/shomei-admin
export EN_SERVER=/path/to/en-server EN_MIGRATE=/path/to/en-migrate
just share-test          # must still pass after the stack refactor
hurl-workbench --workspace hurl-workbench.dhall validate
just interface-test
```

A passing run ends with output like this:

```text
person-journey: 27 requests, 0 failed
administrator-journey: 19 requests, 0 failed
browser boundary: allowed origin uploaded and published; foreign origin refused
Interface workflows passed for the person, the administrator and the browser.
```

The request counts are illustrative. A failure prints the Hurl entry that failed, without secrets. For M3, run these checks:

```bash
just docs-check
just deployment-render-test
HANMOTO_NAGARE_UI_ORIGINS=https://ui.example.test just deployment-render-test
just openapi-check
```

All four must exit 0.


## Validation and Acceptance

This plan is complete when four things hold. First, `just interface-test` passes on a clean checkout with the provider variables set, and running it twice in a row also passes, because each run uses fresh temporary state and generated IDs. Second, emptying `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS` in the runner makes the browser check fail at the allowed-origin `fetch`, and so does granting the administrator a role directly while removing the policy tuple. That second failure shows the journey depends on the inherited policy and not on a direct role. Third, `just share-test`, `just docs-check`, `just deployment-render-test` and `just openapi-check` pass. Fourth, a reader who has only `docs/user/build-a-management-interface.md` and `docs/openapi.json` can find how to authenticate, page a list, retry a mutation safely, handle `current_conflict`, upload and publish, and detect administrator rights.

The early integration check is the first two steps of the person journey (`GET /v1/session` and the create `PUT`) followed by one proxied upload, run against the stack before the rest of the journey is written. It exercises Shomei introspection, En authorization, idempotency and the streaming upload route together. If it fails, fix that path first.

Running against the labs intranet is not required acceptance.


## Idempotence and Recovery

The runner creates everything inside a `tempfile.TemporaryDirectory`, and every process it starts is registered on the `ExitStack`. A normal exit, an exception or Ctrl-C stops PostgreSQL with `pg_ctl -m fast stop`, terminates each child by its own `Popen` handle, and deletes the directory with its tokens. Never stop leftover processes with `pkill`, `killall` or a name match. If a run is killed hard and leaves a server, find it with `lsof -i tcp:<port>`, confirm the command line is one this runner started from the temporary directory, then `kill <pid>`. Generated publication IDs and idempotency keys make reruns independent. The Nagare change is additive and off by default. The optional labs run creates only new publications owned by the operator, so remove them afterwards with the documented erase route.


## Interfaces and Dependencies

Hard prerequisites are EP-9, EP-10, EP-11, EP-12 and EP-13 Complete in the MasterPlan registry. This plan consumes and does not define: `GET /v1/session` (`SessionView`), the Relay `GET /v1/publications` with `status`, `relation` and `q`, `PublicationDetail.capabilities`, the Relay `…/revisions`, `…/roles/{role}`, `…/shares`, `…/labels` and `…/activity` listings, `GET /v1/admin/publications`, `GET /v1/admin/administrators`, the problem catalog, and the CORS setting `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`.

This plan defines `tests/acceptance/standalone_stack.py`, `tests/acceptance/interface-workflows.py`, `tests/acceptance/interface-browser.mjs`, the fragments under `tests/api/journeys/`, and the `person-journey` and `administrator-journey` workflows and recipes and `interface` suite in `hurl-workbench.dhall`. It also defines the `interface-test` recipe in `justfile`, the planning setting `HANMOTO_NAGARE_UI_ORIGINS` in `nagare/Config.hs`, and the documentation pages named in M3.

External tools are `hurl` and `hurl-workbench` from the development shell, Playwright 1.65.1 with Chromium installed as in `browser-isolation-test`, Shomei with session-kind introspection (see `docs/user/operate-standalone.md`), En with arrow-aware lookup at the version EP-13 M1 verified, PostgreSQL's `initdb`, `pg_ctl` and `createdb`, `openssl`, and the `okf` CLI for handles and logs.
