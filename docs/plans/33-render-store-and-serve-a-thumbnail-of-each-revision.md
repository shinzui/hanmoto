---
id: 33
slug: render-store-and-serve-a-thumbnail-of-each-revision
title: "Render, store and serve a thumbnail of each revision"
kind: exec-plan
created_at: 2026-12-17T03:25:57Z
intention: "intention_01ma0zq38ze2e96wd1ex59fcrw"
provenance:
  created_by:
    model: "claude-fable-5-2"
    harness: "claude-code"
    at: 2026-12-17T03:25:57Z
  reviews:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-18T03:39:19Z
      verdict: "changes-requested"
      note: "The CLI accepted 404 and navigated pages. Require observable capture, enforce network isolation and use Nagare’s shared image."
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-18T03:39:19Z
      mode: "update"
      note: "Specify tested Playwright and CDP capture, isolated asset delivery, early Linux checks, lease safety and one shared image."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-18T03:59:59Z
      mode: "implement"
      note: "Implement the isolated thumbnail renderer, publication integration, and acceptance checks."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-18T11:48:28Z
      mode: "implement"
      note: "Record the Labs deployment and authenticated thumbnail check, with the one-day backfill count pending."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-19T11:50:37Z
      mode: "implement"
      note: "Reconcile the one-day backfill count against publication erasures and close the Labs milestone."
---

# Render, store and serve a thumbnail of each revision

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

People find publications by title today, and titles are often alike. A **thumbnail** is
a small picture of the top of a revision's entry page. The web console can show it next
to the title so readers recognize the page at a glance.

Hanmoto queues a capture at publish time, stores the first successful picture beside
the revision's other bytes and deletes it on withdrawal or erasure. An authorized client
can request it with one call.

```text
GET /v1/publications/{publication}/revisions/{revision}/thumbnail
```

The answer is a 640×400 WebP image with an `ETag`, or `404` with the problem code
`thumbnail_unavailable` while the picture is pending or if capture fails. Publish a page
with `hanmoto`, wait a few seconds and save that URL to a file with `curl`. Open the file
to see the first screen of the page.

The console that asked for this is planned in
`mori://shinzui/hanmoto-ui/plans/9-show-publication-thumbnails-that-hanmoto-renders-and-stores`.
That plan builds against the route above and turns its feature on once this plan is deployed.


## Progress

- [x] 2026-12-18 — Milestone 1. The shared image passed sandbox, private
      network and timeout recovery checks with Chromium 161 on native amd64
      Linux as UID 65532 with one CPU and 1 GiB. Gateway isolation and the
      renderer suite passed. The saved 640×400 architecture preview showed
      the heading and 版元 glyphs.
- [x] 2026-12-18 — Milestone 2. The publish recovery and thumbnail store suites passed.
      They exercised stale object replacement, generation-checked deletion,
      erasure, deferred retries, expired claims and late results.
- [x] 2026-12-18 — Milestone 3. The management and OpenAPI checks passed.
      The route served WebP and an empty 304, applied revision authority, and
      left the activity feed unchanged.
- [x] 2026-12-18 — Milestone 4. The disposable stack delivered the 23,926-byte
      architecture thumbnail, returned 304, withheld it from a stranger,
      served it while another revision timed out, and removed it on withdrawal.
      The upgrade journey verified that both earlier revisions were backfilled.
- [x] 2026-12-19 — Milestone 5. The deployment render and Labs isolation
      tests passed. Labs promoted `d2f3d4a` as `hanmoto-00013` and served a
      640×400 WebP and a bodyless 304 to the acceptance publisher. At one
      day, all eight still-eligible historical revisions and the new
      acceptance revision were ready. Three historical revisions had been
      erased. See the [release record](../acceptance/2026-12-18-labs-revision-thumbnails.md).


## Surprises & Discoveries

On 2026-12-17 the proposed Chromium command returned success and a valid 640×400
WebP both for a missing entry and for a page that navigated to that error. The two files
were 1,192 bytes each. The ordinary architecture page still produced 24,508 bytes.
A screenshot file alone cannot prove the entry was captured. See the experiments below.

The amd64 Apple container rendered a test page under UID 65532 and the
production namespace launcher. Rosetta aborted when the process diagnostic
read Chromium's proc entries. The full image check moved to a native amd64
Linux builder. See [FRIC-28](../friction-log/28-rosetta-aborts-chromium-sandbox-process-diagnostics.md).

Nagare 0.28.0 on PATH predates the bucket and key-set DSL used by Hanmoto.
A 0.33.0 build from the registered Nagare source passed the context-free
render checks. See [FRIC-27](../friction-log/27-installed-nagare-cli-cannot-render-the-deployment-declarations.md).

The Labs Kubernetes node was reachable, but the Nagare context guard refused
the release workflow because Application Default Credentials attribute quota
to `tan-ng` instead of `tan-ng-labs`. The existing cluster and workstation
credentials were left in place. See
[FRIC-29](../friction-log/29-labs-rollout-is-blocked-by-the-adc-quota-project.md).

Nagare rejects a worker with a different image in `checkImageAgreement` before deployment.
The shared-image constraint is explicit in [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md)
and `mori://shinzui/nagare/docs/user-manual` (`deploying-apps.md`, “Multi-workload applications”).


## Decision Log

- Decision: A new workload, `hanmoto-renderer`, takes the pictures. The API asks it for one
  picture at a time over HTTP inside the cluster. Rendering does not happen in the API
  process, in the content gateway, or in a client.
  Rationale: Taking a picture means running the page's own scripts in a browser. The API holds
  the database, write access to storage and the key that signs view grants, so a browser must
  not run beside it. The gateway serves the public content domain and must stay small. A
  client cannot do it: the console's preview frame is a sandboxed frame on another origin that
  the embedding page cannot read, and the gateway forbids screen capture with
  `Permissions-Policy: display-capture=()`. A console that rendered on its own server would
  need a view grant per picture. An inherited administrator grant writes a `view_granted`
  activity entry, and a completed entry delivery can count a Kansoku page view.
  Copies held by the console would also escape Hanmoto's erasure path.
  The API calls the renderer, instead of the renderer polling the API,
  because then the renderer needs no credential for the API and no knowledge of the queue; it
  is a function from a revision to a picture.
  Date: 2026-12-16

- **2026-12-17 — Keep storage reads in the trusted Haskell renderer.** It reads the
  manifest once and supplies only requested files from that manifest over private pipes
  to a fresh browser driver. The browser sees a synthetic HTTPS origin with gateway headers.
  This supersedes the loopback HTTP server. It preserves relative asset loading without
  giving the browser a network path or moving a whole 100 MB revision through the API.
  The parent retains read access to the bucket like the gateway. It must never accept an
  object key, digest or fetch URL from the page. A public gateway load would require a
  grant and could count a page view.

- **2026-12-17 — Keep headless Chromium and replace the proposed screenshot command
  with Playwright and the Chrome DevTools Protocol (CDP).** Playwright controls a real
  browser, observes the entry response and navigation, and can answer requests from
  memory. CDP is Chromium's control interface. Its screenshot command outputs WebP
  directly and scales the visible rectangle. This adds Node and a matching driver to
  the image, but avoids a second image encoder and catches the false successes above.
  Use a fresh browser for each picture. Static HTML renderers miss script-driven pages.
  A pool would need a separate proof of state isolation and recovery from hung scripts.

- **2026-12-17 — Isolate the browser at the operating system boundary.** On Linux
  put the driver and its descendants in a private network namespace (their own network
  stack with no route out) and a private process ID namespace for teardown. Keep
  Chromium's own sandbox enabled. Proxy settings and page policy alone cannot demonstrate
  the required isolation. Package the runtime in the existing shared image and launch it
  only in the renderer workload. This increases image size for all workloads. Prove the
  combination early, before relying on it for queue and deployment work.

- Decision: The picture is an object in publication storage, `thumbnails/<publication>/<revision>.webp`,
  written by the API. Its state lives in a PostgreSQL table. The picture is not stored in
  PostgreSQL.
  Rationale: Storage already holds every byte of a publication under typed keys with
  generation-checked deletion (ADR 004), and withdrawal and erasure already queue object
  deletions in the transaction that commits them. Thumbnails follow the same path. Pictures
  measured 24 KB each; at a thousand revisions a day that is about 9 GB a year, which belongs
  in a bucket and not in the transactional database and its backups. Only the API writes the
  object, so the renderer needs no write access.
  Date: 2026-12-16

- Decision: The route authorizes like reading the revision, writes no activity entry, and
  answers `404 thumbnail_unavailable` to a caller who can read the revision only through an
  administrator's inherited authority.
  Rationale: A thumbnail shows content: body text is legible at 640×400. Hanmoto records a
  `view_granted` activity entry when an administrator opens a revision through inherited
  authority so the owner can see it happened. Serving thumbnails to such a caller without a
  record would let an administrator read the first screen of every publication unseen.
  Recording an entry per thumbnail would bury the activity feed, because a list page asks for
  many at once. Withholding keeps the existing promise and costs administrators a placeholder
  on publications where they hold no role of their own.
  Date: 2026-12-16

- **2026-12-18 — Keep binary delivery in the typed Servant route.** The generated
  specification includes a binary `image/webp` body, ETag on both success
  statuses, and a bodyless 304. Browser origins allowed to call management
  APIs can send `If-None-Match` and read `ETag`.

- **2026-12-18 — Match the release browser to a current Playwright release.**
  The locked Nixpkgs package supplies Chromium 149. Build the image using
  Playwright Core 1.66.1 and its Chromium 161.0.8219.4 headless shell, revision
  1260, while preserving Nixpkgs' native Chromium packaging for runtime
  libraries. The image checks the package revision and executable version.

- Decision: One picture per revision: the top 1280×800 CSS pixels of the entry page, scaled to
  640×400, WebP, at most 262,144 bytes, never rendered again once stored.
  Rationale: The first stored capture fixes the preview and its `ETag` even for a page
  whose JavaScript depends on time or randomness. These are the numbers the console plan builds against. 1280×800 is a common laptop
  viewport, and half scale keeps headings readable at 24 KB.
  Date: 2026-12-16


## Outcomes & Retrospective

Hanmoto now queues a picture when publishing a revision, stores the first
successful capture beside the manifest, and serves it to callers with direct
revision authority. A matching ETag yields 304. Withdrawal and erasure remove
the ready state and delete the stored generation. The same renderer brings
older revisions into the queue through the migration.

Local verification passed `just test`, `just browser-isolation-test`,
`just renderer-test`, `just thumbnail-store-test`, `just thumbnail-test`,
`just member-upgrade-test`, `just openapi-check`, `just docs-check` and
`just deployment-render-test`. The native amd64 smoke ran the packaged
`hanmoto-renderer --capture-self-test` from the unpacked shared image in
Bubblewrap as UID 65532 under a systemd scope with a one-CPU quota and a
1 GiB memory limit. Chromium 161.0.8219.4 passed the startup fixture, the
parent loopback check and the renderer namespace and seccomp checks. A timed-out
capture left no owned browser process, and the next capture succeeded.

The Labs operator shell loaded the scoped credentials documented in
`mori://tan/tan-ng-labs/docs/readme` and passed the context guard for
`tan-ng-labs`. The isolated renderer passed its actual pod smoke test before
capture was enabled. Revision `hanmoto-00013` served the release and the
authenticated thumbnail and cache checks passed. All 11 historical revisions
became ready during rollout. At one day, the remaining eight historical
revisions and the new acceptance revision were ready. Publication erasures
accounted for the three removed rows, and the cleanup queue was empty.
The [release record](../acceptance/2026-12-18-labs-revision-thumbnails.md)
includes the brief readiness interruption during promotion and the one-day totals.

- [FRIC-27](../friction-log/27-installed-nagare-cli-cannot-render-the-deployment-declarations.md)
  was accepted. Select the compatible CLI through `NAGARECTL`.
- [FRIC-28](../friction-log/28-rosetta-aborts-chromium-sandbox-process-diagnostics.md)
  was accepted. Run representative Chromium process diagnostics on native amd64 Linux.
- [FRIC-29](../friction-log/29-labs-rollout-is-blocked-by-the-adc-quota-project.md)
  was resolved when the Labs operator shell selected the project-scoped credentials.

## Context and Orientation

### What Hanmoto is

Hanmoto is a Haskell service that publishes HTML pages written by people and agents. A
**publication** has a stable identifier (`pub_…`) and a title. Each time its content changes a
new immutable **revision** (`rev_…`) is published. A revision is described by a **manifest**: a
JSON list of files, each with a relative path, a media type, a size and a SHA-256 digest, plus
the path of the **entry page**, the HTML file a reader sees first. The files themselves are
**blobs**, stored once per digest. Limits are 2,000 files, 25 MB per file and 100 MB per
revision (`defaultManifestLimits` in `hanmoto-core/src/Hanmoto/Publication/Manifest.hs`).

**Publication storage** is a Google Cloud Storage bucket in production and a directory on disk
in development and tests. `hanmoto-core/storage/Hanmoto/Publication/Storage.hs` defines it:

```haskell
blobKey :: Sha256 -> ObjectKey                              -- blobs/sha256/<digest>
manifestKey :: PublicationId -> RevisionId -> ObjectKey     -- manifests/<pub>/<rev>.json
stagingKey :: UploadId -> Sha256 -> ObjectKey

data ObjectReader = ObjectReader
  { inspectObject :: ObjectKey -> IO (Either StorageFailure ObjectInfo),
    openObject :: forall a. ObjectKey -> Maybe Generation -> (ObjectInfo -> BodyReader -> IO a) -> IO (Either StorageFailure a)
  }

data ObjectWriter = ObjectWriter
  { createObject :: ObjectKey -> Word64 -> BodyReader -> IO (Either StorageFailure ObjectInfo),
    copyObjectIfAbsent :: ObjectKey -> Generation -> ObjectKey -> IO (Either StorageFailure ObjectInfo),
    deleteObject :: ObjectKey -> Generation -> IO (Either StorageFailure Bool),
    listBlobs :: IO (Either StorageFailure [(Sha256, ObjectInfo)])
  }

readManifest :: ObjectReader -> Word64 -> PublicationId -> RevisionId -> IO (Either StorageFailure (ObjectInfo, Manifest))
readBlob :: ObjectReader -> Sha256 -> (ObjectInfo -> BodyReader -> IO a) -> IO (Either StorageFailure a)
```

A **generation** is an opaque version label storage gives each object when it is created.
`createObject` fails with `AlreadyExists` when the key is taken, and `deleteObject` deletes
only the generation it is given. A `BodyReader` is an `IO ByteString` that returns the next
chunk, and an empty chunk at the end. The backends are
`hanmoto-core/storage/Hanmoto/Publication/Storage/Filesystem.hs` (`filesystemReader`,
`filesystemWriter`) and `.../Storage/Gcs.hs` (`gcsReader`, `gcsWriter`), with Google
credentials from `.../Storage/Federation.hs` (`newGcsEnvironment`, `readOnlyStorageScope`).

### How a revision is published, withdrawn and erased

`hanmoto-core/storage/Hanmoto/Publication/Storage/Publish.hs` holds this logic. A `Publisher`
bundles a reader, a writer, the database connection string and limits.

`publishRevision` verifies the uploaded files, writes the manifest object, and commits the
revision. In the same database transaction `finishAttempt` marks the row in
`hanmoto.publish_attempts` as committed and inserts the entry page's text into
`hanmoto.revision_text_maps`. That insert is the precedent for this plan: data derived from a
revision, created in the transaction that commits it.

`retireRevisions` implements both `withdrawRevision` (one revision) and `erasePublication`
(all of them). Inside the committing transaction it copies the affected manifests into the
queue table `hanmoto.manifest_cleanup` and deletes the affected rows of
`hanmoto.revision_text_maps`. After the commit it deletes each queued manifest object with
`deleteManifest` and removes the queue row. If a deletion fails the caller gets
`CleanupPending` and the queue row stays. `sweepStorage` in the same module drains the queue
and collects unreferenced blobs, but on 2026-12-16 nothing except the test
`hanmoto-core/storage-test/PublishRecoveryTest.hs` calls it: `docs/initial-spec.md` names a
sweep workload that no program runs yet. A manifest whose deletion failed therefore waits for
the next withdrawal or erasure in the same publication. This plan does not fix that for
manifests and blobs, and does not rely on it for thumbnails. Everything that touches one
publication's objects runs inside `withPublicationLock`, a PostgreSQL advisory lock named
after the publication, so a publish, a withdrawal and a sweep never interleave.

The tables are created by numbered SQL files in `hanmoto-migrations/migrations/application/`,
listed in the file `manifest` beside them. The latest is `0017-publication-analytics.sql`. The
`hanmoto-migrate` program applies them. `0003-publish-attempts-and-cleanup.sql` created
`publish_attempts`, `manifest_cleanup` and `revision_text_maps`, and
`0009-publication-revisions.sql` created `hanmoto.publication_revisions`, one row per revision
with `published_at` and `withdrawn_at`.

### How content reaches a reader today

`nagare/Config.hs` deploys three programs from one container image: `hanmoto-migrate`,
described above, and two long-running ones.

`hanmoto-server` (`hanmoto-server/app/Main.hs`, `hanmoto-server/app/Standalone.hs`) is the
management API under `/v1`, plus the viewer shell. It reads and writes storage, owns the
database and signs view grants. Its settings are environment variables named `HANMOTO_…`,
declared in `Standalone.hs` with the Settei library (a list of pairs such as
`("ANALYTICS_POLICY_TOKEN", "analytics-policy-token")` and a `Config` value that parses each).
It already runs background loops beside the web server, started with `withAsync` near the end
of the function that builds the `Management` record: `pruneFacts`, `recoverAnalytics` and
others.

`hanmoto-gateway` (`hanmoto-server/gateway-app/Main.hs`, library code in
`hanmoto-server/gateway/Hanmoto/Gateway.hs`) is the **content gateway**. It serves a
revision's files on a separate domain, one host per publication, under the path
`/~g/<grant>/…`. A **view grant** is a signed token the API mints after checking that a caller
may read a revision. The gateway holds only a read-only storage grant and the keys that verify
grants. Every response carries the headers built by `headers` in `Gateway.hs`, most
importantly this Content Security Policy, where `<origin>` is the publication's own origin:

```text
default-src 'none'; sandbox allow-scripts; base-uri 'self'; form-action 'none';
frame-ancestors <shell origins>; script-src 'unsafe-inline' <origin> data: blob:;
style-src 'unsafe-inline' <origin> data: blob:; font-src <origin> data: blob:;
img-src <origin> data: blob:; media-src <origin> data: blob:; connect-src <origin>
```

Scripts run in a sandbox with an opaque origin. The policy restricts resource loads.
A top-level document can still attempt to navigate away. `serveFile` in the same module adds
`Access-Control-Allow-Origin: null` and `Cross-Origin-Resource-Policy: cross-origin` to
styles, scripts, fonts, images, audio and video (`embeddableAsset`), because a sandboxed page
could not load them otherwise. `requestedFile` maps a request path to a manifest file. The
entry page also gets a small script appended (`bridgeScript`) that talks to the viewer shell;
a thumbnail does not need it.

When Kansoku analytics is configured the gateway reports a page view for each completed
delivery of an entry page. The renderer in this plan never goes through the gateway, so it
cannot cause one.

### How the management API is built

Routes are declared as Servant records in `hanmoto-api/src/Hanmoto/Api/Publication.hs`. A
route for one publication is a field of `PublicationRoutes`, for example:

```haskell
revision :: mode :- "revisions" :> Capture "revision" Text :> Credentials (Reply 'GET "Requested revision" RevisionView),
viewGrant :: mode :- "revisions" :> Capture "revision" Text :> "view-grant" :> Credentials (Reply 'POST "Revision view grant" ViewGrant),
```

`Credentials` adds the `Authorization` and `X-En-Biscuit` headers. `Reply` is a Servant
`MultiVerb` whose answers are a JSON value or a **problem document**: a JSON error body in the
RFC 9457 format with a stable `code`. The answers are listed in the type `Responses` in
`hanmoto-api/src/Hanmoto/Api/Result.hs`, which also holds the catalog of problem codes as
values of `ProblemSpec` (code, status, title, retryable), such as
`viewSigningUnavailable = ProblemSpec "view_signing_unavailable" 503 "Dependency unavailable" True`.
Every route so far answers JSON. This plan adds the first route that answers an image.

Handlers are in `hanmoto-server/src/Hanmoto/Server/Management.hs`. The handler for `revision`
parses the two identifiers and calls `authorizedRevision`. That function, through
`resolveAuthorizedRevisionWithPermissions`, asks the authorization service **En** whether the
caller holds `View` on the publication, hides the revision unless the publication is active
and the revision is not withdrawn, and additionally requires `ViewHistory` unless the revision
is the current one or carries a label. It returns the list of permissions it relied on.
`inheritedAuthority` then tells whether the caller holds any of those permissions only through
the administrator relation and not through a role of their own. `issueViewGrant` uses exactly
this pair to decide whether to record a `view_granted` activity entry.

`hanmoto-server/src/Hanmoto/Server/App.hs` assembles the application. Two details matter
here. `protectManagement` adds `Cache-Control: private, no-store` to every `/v1` response.
`analyticsPolicy` is a precedent for a call between Hanmoto's own workloads: it answers
`GET /internal/publications/<id>/analytics` only to a caller that presents a dedicated bearer
token, a `PolicyReaderToken` from `hanmoto-core/src/Hanmoto/Publication/Analytics.hs`, which
is 32 random bytes in base64url compared in constant time.

`hanmoto-api/src/Hanmoto/Api/OpenApi.hs` generates `docs/openapi.json` from the route types
and assigns each operation an identifier from the list `operationIds`. `just openapi` writes
the file and `just openapi-check` fails when it is out of date.

### How Hanmoto is deployed

**Nagare** (`mori://shinzui/nagare`) is the platform: a single-node Kubernetes cluster with a
command, `nagarectl`, that deploys what `nagare/Config.hs` describes. That file declares one
application with a web service `hanmoto` (the API), a **worker** `hanmoto-gateway` (a
long-running process with a fixed number of copies), and a release task `hanmoto-migrate`. The
gateway is declared with `webWorker "hanmoto-gateway" (imageName settings)`, its own command,
`managedEnv .~ NoManagedEnv` so it inherits none of the application's secrets, the bucket
binding, and `http ?~ WorkerHttp {port = gatewayPort, content = Just route}`. A worker whose
`WorkerHttp` has `content = Nothing` gets only a cluster-internal Service named after the
worker, which other workloads in the namespace reach as `http://<worker>:<port>`; Nagare's own
test `cli/nagarectl/test/ContentRouteSpec.hs` in `mori://shinzui/nagare` states this as "a
worker with a port and no route gets only its Service". Bucket access is granted per workload
in `nagare/Buckets.hs` with `BucketGrant {… access = ReadOnly …}`, described in
`docs/user/object-storage.md` of `mori://shinzui/nagare/docs/user-manual`.

The image is built by `flake.module.nix` (`dockerImage`, for `x86_64-linux` only) from the
Haskell executables and a certificate bundle, and runs as user `65532`. `docs/user/deploy-on-nagare.md`
is the operator's guide, and `tests/deployment/render.py`, run by
`just deployment-render-test`, renders `nagare/Config.hs` and checks both executables accept
the environment it produces.

### Tests and tools that exist

`just test` runs the Haskell suites. Focused recipes include `just gateway-test`
(`hanmoto-server:hanmoto-server-gateway`), `just management-test`
(`hanmoto-server:hanmoto-server-management`, which builds a `Management` over
`filesystemReader`/`filesystemWriter` in a temporary directory and a disposable PostgreSQL),
and `just publish-recovery-test` (`hanmoto-core:hanmoto-core-publish-recovery`, which
exercises `sweepStorage`). Browser-driven recipes such as `just interface-test` install
Playwright 1.65.1 under `.dev/hanmoto-browser` and download a headless Chromium with
`playwright install --only-shell chromium`. `tests/acceptance/standalone_stack.py` starts
real Shōmei (identity), En, PostgreSQL, `hanmoto-server` and `hanmoto-gateway` on loopback
ports with filesystem storage; its `start_stack` accepts `extra_server_env` and returns an
object whose `gateway_env["HANMOTO_GATEWAY_FS_ROOT"]` is the storage directory.

### Decisions already on record

These ADRs in `docs/adr/` bind this work.

[ADR 001](../adr/001-compose-one-postgresql-migration-plan.md): application tables live in the
`hanmoto` schema, in numbered migrations applied by `hanmoto-migrate`.
[ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md): what belongs to a
revision is committed in the transaction that appends its event, and erasure removes the
removable rows in the erasure transaction.
[ADR 004](../adr/004-bind-object-operations-to-generations.md): readers and writers are
separate, object keys are typed, deletion checks the generation, and everything for one
publication holds the publication lock.
[ADR 005](../adr/005-gate-management-on-publication-authority.md): a revision lookup checks
current and label eligibility before relying on view permission.
[ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md): authored HTML runs only on
isolated origins, never beside application authority.
[ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md): one application on
Nagare, the API reads and writes the bucket, the gateway only reads it and inherits no
application secret.
[ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md):
errors are problem documents from one catalog of codes.
[ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) and
[ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md):
administrators act through an inherited relation, direct roles stay a separate basis for
audit decisions, and activity is erased with the publication.

No ADR covers derived renditions of a revision or running a browser. Milestone 1 writes
`docs/adr/021-render-thumbnails-in-an-isolated-worker-and-store-them-beside-manifests.md`.

### What the experiments showed

The CLI commands here are historical evidence. Use the driver under Interfaces
and Dependencies for implementation. The original experiments ran on 2026-12-16 on macOS with the headless Chromium that Playwright
installs (`chrome-headless-shell`, the browser without a window or user interface), against
`docs/artifacts/hanmoto-architecture.html` served from a loopback server with the gateway's
Content Security Policy.

The command line alone takes the picture. This command wrote a 640×400 WebP of 24,508 bytes
in 0.2 to 0.45 seconds, showing the page laid out for a 1280-pixel-wide window:

```bash
chrome-headless-shell --headless --window-size=1280,800 --force-device-scale-factor=0.5 \
  --hide-scrollbars --user-data-dir="$PROFILE" --screenshot="$OUT/thumbnail.webp" "$URL"
```

The output format follows the file extension. For comparison, the same picture was 54,710
bytes as PNG and 37,546 as JPEG, and a full-size 1280×800 WebP was 63,942 bytes. Chromium
writes WebP in the extended container form, whose header starts `RIFF`, four length bytes,
`WEBP`, `VP8X`; the width minus one is the three little-endian bytes at offset 24 and the
height minus one the three at offset 27. A parser written from that read 640×400 from the
file.

`--virtual-time-budget=3000` lets the page's timers run for three simulated seconds before
the picture is taken, without waiting three real seconds: a page that changed its heading in
a three-second timer was captured after the change, in 0.2 seconds. A page with an interval
that never stops was captured normally. `--timeout=3000` bounds the wait for a page whose
image never finishes loading. Neither flag stops a script that loops forever: that process
had to be killed from outside, and wrote no file.

The earlier proxy tests blocked selected HTTP destinations with a custom bypass list.
A blocked navigation still produced a blank picture. Those tests establish neither the
identity of the captured document nor isolation of every network protocol.

On 2026-12-17 the review repeated the command with the original 3-second virtual budget,
10-second timeout and proxy flags on macOS using Playwright 1.65.1's Chromium headless
shell (build 1255). A 404 response and a script assigning `location.href="/missing"`
both passed the proposed exit, format, size and dimension checks. Playwright rejected
the former by status and detected the latter through request interception.

A second prototype fulfilled `https://render.invalid/~g/render/index.html` in memory with
the gateway policy, waited three real seconds and used the CDP options below. The
architecture page decoded to 640×400 at 23,926 bytes. A separate fixture loaded relative
CSS with a blue border at desktop width and changed its background to green after two
seconds. Decoded pixels at (300,20) and (300,200) were RGB (0,0,255) and (0,255,1).
That valid page was only 1,926 bytes. A minimum byte count would reject real content.
Setting only the Playwright device scale to 0.5 gave a 1280×800 CDP result in the first
trial. Set the device scale to 1 and scale the capture rectangle explicitly.

A local Apple container running Debian 13 as UID 65532 started the namespace command
below with only loopback and PID 1. Remounting `/proc` was refused. This checked the
launcher only. Chromium inside those namespaces with the image's fonts, the platform's
restrictions and the read-only storage parent remains unverified.


### The design in one page

A new table, `hanmoto.revision_thumbnails`, has one row per revision that should have a
picture, in state `pending`, `ready` or `failed`. Publishing inserts a `pending` row in the
committing transaction. A migration inserts rows for revisions that already exist.

A loop inside `hanmoto-server` claims one due row immediately before sending
`POST /render` with its identifiers to `hanmoto-renderer`. The renderer reads the
manifest, starts an isolated driver and supplies only that revision's assets on demand.
After a successful entry load and a bounded wait, the driver captures the first screen.
The API checks the returned WebP, writes it to
`thumbnails/<publication>/<revision>.webp`, and marks the row `ready` with the object's
generation and a digest. A capture that fails five times with growing delays between
attempts is marked `failed`.

Withdrawing a revision or erasing a publication deletes the rows in the committing
transaction and queues the objects for deletion, exactly as manifests are handled.

The route reads the row. A `ready` row answers 200 with the object's bytes, or 304 when the
caller already has that `ETag`. Anything else answers `404 thumbnail_unavailable`.

Without a renderer, new rows stay `pending` and return 404. Previously stored
pictures remain readable until retirement. Cleanup runs in either configuration.


## Plan of Work

### Milestone 1: the renderer turns a stored revision into a picture

At the end of this milestone a new program, `hanmoto-renderer`, answers `POST /render` with a
WebP of a revision it finds in storage. Nothing else in Hanmoto uses it yet. It is verified on
its own with a real browser.

Start with a small driver using the capture contract below and an in-memory fixture.
Run it in the shared Linux image as UID 65532 with the exact production launcher. Use
the Linux checks under Concrete Steps before building out storage or the queue. Proceed
when the fixture renders, network isolation holds and a timed-out child leaves no browser.
If the target runtime refuses the sandbox or namespaces, keep rendering disabled there
and record the specific restriction. A host-only screenshot cannot satisfy this check.

After the proof, write
`docs/adr/021-render-thumbnails-in-an-isolated-worker-and-store-them-beside-manifests.md` in
the form of the existing ADRs: a title line `# ADR 021. …`, `Status accepted, <date>.`, then
`## Context`, `## Decision` and `## Consequences`. Summarize the chosen boundaries, their
cost and the evidence for them. Update ADR 008's workload count and grants when the
worker is declared. Check the next available ADR number before writing.
This plan is already listed in `mori/agent-plans.dhall` as `planned`, because the console plan
refers to it by its `mori://` address. Replace that entry with an `AgentPlans.ExposedPlan`
whose status is `AgentPlans.PlanStatus.InProgress`, following the two `InProgress` entries at
the end of that list.

Share the gateway's content rules so the renderer cannot drift from them. Create
`hanmoto-server/gateway/Hanmoto/Gateway/Content.hs` in the `content-gateway` library and move
three things from `Hanmoto.Gateway` into it: `requestedFile`, `embeddableAsset`, and the
header builder, renamed `contentHeaders` and changed to take the list of frame ancestors as
text instead of the whole `GatewaySettings`. Add a function `representationHeaders` that
returns the entry-aware content type and the null-origin CORS header for embeddable
assets or JSON. Keep the resource policy in `contentHeaders`, passing `cross-origin`
only for `embeddableAsset` and `same-site` otherwise. `Hanmoto.Gateway` imports them and behaves exactly as
before; `just gateway-test` proves that.

Add the shared constants and checks to a new module in the core library,
`hanmoto-core/src/Hanmoto/Publication/Thumbnail.hs`: the width 640, the height 400, the byte
limit 262,144, a `RendererToken` with the same three functions as `PolicyReaderToken`, and
`webpDimensions`, which reads the width and height from the first 30 bytes of a WebP file.
Add `thumbnailKey` to `Hanmoto.Publication.Storage` beside `manifestKey`.

Add the renderer as a library and an executable in `hanmoto-server/hanmoto-server.cabal`, the
way the gateway is split into `library content-gateway` and `executable hanmoto-gateway`: a
`library thumbnail-renderer` with `hs-source-dirs: renderer`, an
`executable hanmoto-renderer` with `hs-source-dirs: renderer-app`, and a
`test-suite hanmoto-server-renderer` with `main-is: RendererTest.hs`. Give the test
binary a `--serve-fixtures` mode using the same HTTP app and filesystem storage on
loopback for acceptance on macOS. Keep this mode out of the production executable.
The library has three modules.

`Hanmoto.Renderer.Content` resolves requests against the loaded manifest. Keep the
gateway's `/~g/<grant>/` path shape with `render` in place of a grant. Strip the fixed
prefix, percent-decode each path segment once as UTF-8 and use `requestedFile`. Ignore
the query for lookup. Reject malformed paths and encoded separators. Only allow GET
and HEAD. An unknown asset gets 404. Use `readBlob` for the selected digest and check
the declared and actual lengths as `serveFile` does. Supply `contentHeaders` with
`frame-ancestors 'none'` and origin `https://render.invalid`. Preserve UTF-8 for the entry,
media types, opaque-origin access to assets and JSON, and resource policy. Omit the
selection bridge and analytics. A failed read for a declared file fails the render even
if the browser finishes loading. Propagate temporary storage errors as 503.

`Hanmoto.Renderer.Chromium` uses `System.Process` to start the Node driver
`hanmoto-server/renderer/capture.mjs` with private input and output pipes. Follow the
protocol and lifecycle below. The parent owns the storage reader and token. Pass a fresh
temporary home and temp directory, the runtime path, test browser cache path and font configuration only. Pass
absolute module and browser paths as arguments where needed. Close unrelated file
descriptors. Never forward credentials, proxy settings, caller headers or page-controlled
arguments. Discard raw browser output after draining it with bounded memory. Log only
failure categories and sanitized startup diagnostics.

`Hanmoto.Renderer` authenticates `POST /render`, bounds the JSON body to 4 KiB,
parses typed identifiers, takes a free render slot or returns 503, and reads the
manifest with the gateway's 1,000,000-byte limit. Release the slot after cleanup on
every exit. Start with one slot. Serve `/health/live` throughout startup and return
503 from `/health/ready` until a known in-memory entry and CSS pass the same capture
path with the expected dimensions and colors. Exit unsuccessfully on self-test failure.
Test sandbox and namespace enforcement separately from image correctness.

In `hanmoto-server/renderer-app/Main.hs` follow `hanmoto-server/gateway-app/Main.hs`
for Settei, `--check-config`, storage selection and `readOnlyStorageScope`. Production
always uses the isolated launcher. On macOS only the test harness may run the driver
directly against synthetic or checked-in fixtures. Keep the production executable
closed to live publications on unsupported hosts.

Add `hanmoto-server/test/RendererTest.hs`. Always test token rejection, manifest lookup,
method and path rejection, headers, short reads, protocol limits, malformed WebP and
failure mapping. Run browser cases when the test recipe sets `HANMOTO_PLAYWRIGHT_MODULE`.
Use `filesystemWriter` to seed revisions. Decode the actual WebP in a clean, trusted
test page via an image and canvas, with no authored script. For the desktop fixture,
use a blue 100 CSS pixel border only above 1200 CSS pixels, red background turning lime
after two seconds, and a local image at a known location. Assert the three colors at
interior pixels with tolerance for lossy encoding. Place a fourth marker below the
fold and check it stays out of frame. Repeat with the timer removed and expect red.
Use a local font fixture and compare loaded and fallback text metrics.

Require a missing manifest to give 404. Simulate an entry error, a script navigation,
a refresh to a second document and a never-finishing load. Each must fail without
a picture. Check that a separate loopback listener sees no navigation, image or fetch
request. Exercise an endless script, require timeout within 25 seconds, verify cleanup
and immediately render a healthy page. Include an oversized output and a busy worker.
Finally render `docs/artifacts/hanmoto-architecture.html` through authenticated
`POST /render` and save `.dev/renderer-test-architecture.webp`.

Acceptance requires the Linux checks, unchanged `just gateway-test` and
`just browser-isolation-test`, and passing `just renderer-test`. Open the saved
architecture picture and confirm the top of the page and the 版元 glyphs are legible.

### Milestone 2: Hanmoto queues, stores and deletes thumbnails

At the end of this milestone publishing a revision leads to a stored picture and a `ready`
row, and withdrawal and erasure remove both. No route serves it yet.

Add `hanmoto-migrations/migrations/application/0018-revision-thumbnails.sql` with the SQL
under Interfaces and Dependencies and add its file name as the last line of `manifest` in the
same directory. It creates the state table and the cleanup queue and inserts a `pending` row
for every revision that is committed, not withdrawn, and not in an erased publication. The
`requested_at` of those rows is the revision's publication time; new rows use the current
time. The worker takes the newest request first, so freshly published revisions are not stuck
behind the backlog.

Add the storage operations in a new module,
`hanmoto-core/storage/Hanmoto/Publication/Storage/Thumbnail.hs`, and export from `Publish.hs`
the private helpers it needs (`withPublicationLock`, `sql`, `store`, `write`, `statement`),
or keep them private and put the new functions in `Publish.hs` if that reads better. The
operations are: claim due rows; store a picture; record a failure; give an attempt back; read
a `ready` row; list and delete queued objects.

Claim one row immediately before each request. Select the publication of the newest
due row and take `withPublicationLock` for it. Inside the lock a single statement takes
that publication's newest due `pending` row with `FOR UPDATE SKIP LOCKED`, increments `attempts`,
assigns a fresh random `claim_id` and advances `next_attempt_at` by two minutes doubled
per prior attempt, capped at 32 minutes. A crashed worker's row becomes due again.
A batch of four 60-second requests could outlive the first two-minute lease. Never
preclaim the batch. Guard every completion, failure and return by both identifiers,
`pending` and the exact claim ID. Clear the ID when releasing the claim. A returned
attempt number can be reused, so it cannot identify the claimant.

Release the publication lock before the HTTP request. If a competing worker claimed
the last eligible row, retry selection. Keep object I/O outside SQL transactions.

Storing takes `withPublicationLock` again and checks that the row is still `pending`
with this claim ID. Stop quietly otherwise. Inspect the object key and delete any
stale generation left by a crash before recording success. The worker creates the
object, then updates the row to `ready` with the generation, the byte count, the time and the
lower-case hexadecimal SHA-256 of the bytes.

Hook publishing: in `finishAttempt`, where the text map is inserted when `changed` is true,
insert the `pending` row with `ON CONFLICT DO NOTHING`.

Hook retirement: in `retireRevisions`, inside the transaction callback, insert the affected
rows' keys into `hanmoto.thumbnail_cleanup` and delete the affected rows from
`hanmoto.revision_thumbnails`, using the same `publication` and optional `revision` value the
neighbouring statements use. After the commit, beside the loop over `pendingManifests`, run
the queued thumbnail deletions for the publication: inspect the object, delete the generation
found if there is one, remove the queue row. A missing object counts as deleted. A failure is
reported as `CleanupPending`, as a manifest's is. In `sweepStorage`, drain up to 100 queued
thumbnail deletions under each publication's lock before the manifest loop, so the sweep stays
complete for whoever runs it one day. Because no program runs the sweep today, export the
drain on its own as `cleanThumbnails`, and have the API call it once a minute from a loop that
runs whether or not a renderer is configured. A thumbnail of withdrawn or erased content then
leaves storage within about a minute of storage being reachable, and is never served in the
meantime because its row is gone. Deleting by inspection is safe because once the row is gone
nothing creates that object again: storing checks the row under the same lock.

Add the worker in a new module, `hanmoto-server/src/Hanmoto/Server/Thumbnails.hs`. One pass
handles up to four rows, claiming each only as it starts. It sends the request to the
renderer with the `http-client` manager the server already has, with a 60-second response
timeout and no redirects. Stream at most 262,145 bytes. Store only a 200 with
`image/webp` and a bounded WebP passing `validThumbnail`. Treat malformed or oversized 200 answers
as failed captures, the same as 422. A 404 marks the row `failed` with the reason `revision_unavailable`. A 422
leaves the row `pending` for its next attempt, or marks it `failed` with the renderer's reason
on the fifth or any later attempt. Anything else — the renderer is down, answers 401 or 5xx, or
times out — is not the page's fault: the attempt is given back by subtracting one from
`attempts` and setting `next_attempt_at` to thirty seconds from now. The loop runs a pass
every five seconds and logs one line per failure.

Wire it in `hanmoto-server/app/Standalone.hs`: two optional settings, `renderer-url` (parsed
with `privateOrigin`, like `mori-url`, so a cluster service address is accepted) and
`renderer-token` (a secret parsed with the new token function), with the environment names
`HANMOTO_RENDERER_URL` and `HANMOTO_RENDERER_TOKEN`. Reject a configuration that sets only one
of them. When both are set, start the loop with `withAsync` beside `recoverAnalytics`. Start
the once-a-minute `cleanThumbnails` loop the same way, unconditionally.

Test it at two levels. Extend `hanmoto-core/storage-test/PublishRecoveryTest.hs`, or add a
suite beside it, to prove with filesystem storage and the disposable database: publishing
inserts one `pending` row; storing makes it `ready` and the object exists with the stored
generation; storing again after a simulated failed update replaces the stale object;
withdrawing deletes row and object; erasing deletes all rows and objects of the publication;
a queued deletion left behind is finished by `cleanThumbnails`, and by `sweepStorage`; storing
for a row that was withdrawn in the meantime writes nothing. Add `hanmoto-server/test/ThumbnailsTest.hs` as
`test-suite hanmoto-server-thumbnails` with a stub renderer, a small WAI application started
with Warp's `testWithApplication`, to prove the worker's handling of 200, 404, 422 five times,
a refused connection, an oversized body and a body with the wrong dimensions.
Expire one lease and reclaim it. A late success, failure or return from the old worker
must leave the new claim and any stored object untouched. Add the recipe
`thumbnail-store-test` for it.

Acceptance: `just publish-recovery-test`, `just thumbnail-store-test` and `just test` pass.

### Milestone 3: callers read a thumbnail through the management API

At the end of this milestone the route exists, is documented in the OpenAPI file, and is
covered by the management suite.

Begin with the one uncertain interface. Every existing route answers JSON through `Reply`, and
this route must answer image bytes with an `ETag` header, or an empty 304. Servant's
`MultiVerb` has the pieces (`RespondAs` with a content type of your own, `RespondEmpty`,
`WithHeaders`), but whether `servant-openapi-hs` renders them has not been tried in this
repository. Declare the route as under Interfaces and Dependencies, with a new content type
`WebP` (`image/webp`), run `just openapi`, and read the new path in `docs/openapi.json`. If it
shows the 200 answer with `image/webp` and the `ETag` header, and the 304, continue. If the
generator rejects the type or renders it wrongly, keep the handler logic and serve the path
from a WAI middleware in `Hanmoto.Server.App`, placed like `analyticsPolicy` but inside
`protectManagement`, and add the path to the document by hand in `openApi` with the lens
operators that file already uses. Record which way it went in the Decision Log.

Add `thumbnailUnavailable = ProblemSpec "thumbnail_unavailable" 404 "Thumbnail unavailable" False`
to the catalog in `Hanmoto.Api.Result`, add `getRevisionThumbnail` to `operationIds`, and add
the field `thumbnail` to `PublicationRoutes` next to `viewGrant`.

Write the handler in `Hanmoto.Server.Management` next to `issueViewGrant`. It parses the
identifiers, calls `resolveAuthorizedRevisionWithPermissions False`, and calls
`inheritedAuthority` with the returned permissions. If the caller relies on inherited
authority it fails with `thumbnail_unavailable`. Otherwise it reads the `ready` row; no row,
or a row in another state, is `thumbnail_unavailable`. The `ETag` is the first 32 characters
of the stored digest in double quotes. If the request's `If-None-Match` contains that value
(ignoring a leading `W/`, and accepting a comma-separated list or `*`), the answer is 304 with
the `ETag` and no body. Otherwise the handler opens the object with the stored generation
through `environment.publisher.reader`, reads at most 262,144 bytes, and answers 200. A
missing object or a changed generation is `thumbnail_unavailable`; any other storage failure
is the existing `storage_unavailable`. The handler writes no activity entry.

Both the 200 and the 304 carry `Cache-Control: private, no-cache`, which lets a browser keep
the picture and ask before each use. Change `protectManagement` so it adds
`private, no-store` to every management response except a successful thumbnail 200
or 304. Preserve exactly one cache policy on each response, including errors.

If the Haskell client package (`hanmoto-client`) derives a client from `PublicationRoutes`,
give the new content type the instance it needs to compile; no command is added to the
`hanmoto` CLI.

Extend `hanmoto-server/test/ManagementTest.hs`, which already publishes revisions against a
real En: after storing a picture for a revision directly through the storage operation, the
owner gets 200 with `image/webp`, the bytes that were stored, an `ETag` and
`Cache-Control: private, no-cache`; the same request with that `ETag` in `If-None-Match` gets
304 with no body; a request without a token gets 401; a person with no role gets the same
answer as for `GET …/revisions/{revision}`; a reader with `view` but not `view_history` gets
the thumbnail of the current revision and not of an older one; an administrator with no role
of their own gets `404 thumbnail_unavailable`, and the activity feed has no new entry; a
revision with a `pending` or `failed` row gets `404 thumbnail_unavailable`; after withdrawal
the route answers as `GET …/revisions/{revision}` does. One more assertion: another `/v1`
route still answers `Cache-Control: private, no-store`.

Describe the route in `docs/user/publication-api.md`: what it returns, the 404 code, that
pictures appear a few seconds after publishing, and that administrators need a role of their
own to see one.

Acceptance: `just management-test`, `just openapi-check`, `just docs-check` and `just test`
pass.

### Milestone 4: the whole path works on one machine with real programs

At the end of this milestone one command proves the feature end to end with the real server,
the real renderer and a real browser.

Write `tests/acceptance/thumbnails.py` on `standalone_stack.py`. It picks a free port and a
random token for the renderer, starts the stack with `extra_server_env` naming them, then
starts `hanmoto-renderer` with `HANMOTO_RENDERER_FS_ROOT` set to the stack's storage
directory, the same token and the driver settings from milestone 1. On macOS use
the test binary with `--serve-fixtures` when `HANMOTO_RENDERER_FIXTURE_MODE=1`.
Wait for readiness. The script adds a person, publishes
`docs/artifacts/hanmoto-architecture.html` with the `hanmoto` command the way
`tests/acceptance/interface-workflows.py` does, and then checks, in order: polling the route
for up to 60 seconds yields 200; the body starts with `RIFF`, has `WEBP` at offset 8, and its
header says 640×400; the size is at most 262,144 bytes and the decoded picture
contains the architecture heading (compare visually with the milestone 1 reference); repeating the request with the `ETag`
yields 304; a second person with no role gets what they get for the revision itself; the
publication's activity feed has no `view_granted` entry; a second revision whose only script
is `for(;;){}` never gets a thumbnail while the first one still answers 200, and publishing it
returned as fast as any publish; after withdrawing the first revision the route no longer
answers 200 and no file remains under `thumbnails/` for it in the storage directory. Add the
recipe `thumbnail-test`.

Add one check to the upgrade journey that `just member-upgrade-test` runs. That journey is the
`journey == "upgrade"` branch of `tests/acceptance/member-workflows.py`; it starts the stack
with the previous release's migrations (`previous=True`) and then applies the current ones.
The check: a revision published before the upgrade has a `pending` row afterwards.

Acceptance requires `just thumbnail-test` and `just member-upgrade-test` to pass.
Open the saved picture and compare it with the page.

### Milestone 5: the renderer runs on Nagare and the owner accepts it

At the end of this milestone the Labs deployment renders thumbnails and the console can turn
its feature on.

Use the shared `dockerImage` from milestone 1. In `flake.module.nix` keep the API as
the default command and UID 65532. Include `hanmoto-renderer`, the pinned Node runtime,
the capture script, matched Playwright core and Chromium headless shell, the namespace
launcher and fonts. Add port 8082. Set `FONTCONFIG_FILE` for the driver from
`pkgs.makeFontsConf` over `noto-fonts`, `noto-fonts-cjk-sans` and
`noto-fonts-color-emoji`. Set runtime paths explicitly. Never locate executables by
scanning the Nix store. Repeat the milestone 1 smoke test on the release image.

Declare the workload. In `nagare/Buckets.hs` add a `ReadOnly` grant on the publications
bucket for the workload `hanmoto-renderer`, without URL signing. In `nagare/Config.hs` add a
worker modelled on the gateway: its own command, `NoManagedEnv`, the bucket binding, an HTTP
port 8082 with `content = Nothing`, a readiness probe on `/health/ready`, one replica, and
resource limits (start with one CPU and 1 GiB of memory, which bounds what a page can use).
Give the renderer's token to both sides from one dedicated Secret, the way `kansokuEnv` binds
`HANMOTO_ANALYTICS_POLICY_TOKEN` to the API and the gateway, and add
`HANMOTO_RENDERER_URL=http://hanmoto-renderer:8082` to the API's environment. Make all of it
conditional on a new planning variable, `HANMOTO_NAGARE_RENDERER_SECRET`, so a deployment
without it retains the existing workload and grant set. Use `imageName settings` and
`PrebuiltImage tag` exactly like the gateway. Verify the rendered worker references the
same image, lacks database, signing and analytics credentials, and has no public route.
Run the isolation smoke test with the actual pod's security settings before enabling
claims on real revisions. If the kernel or platform blocks it, leave the worker disabled,
record the error and resolve platform support before rollout. Do not weaken the sandbox.

Extend `tests/deployment/render.py` to check that the rendered renderer environment is
accepted by `hanmoto-renderer`'s diagnostic mode, as it does for the other two executables,
and that the rendering without the new variable has no renderer. Update
`docs/user/deploy-on-nagare.md` (building and publishing the shared image, creating the token
with `openssl rand -base64 32 | tr '+/' '-_' | tr -d '='`, the new variables) and
`docs/user/operate-standalone.md` (the two server settings and the renderer's settings). Add a
capability document to the `docs/capabilities/` bundle in the form of its neighbours, and a
line to `README.md`.

Deploy to Labs, publish a page, and fetch its thumbnail. Record the owner's acceptance in
`docs/acceptance/<date>-labs-revision-thumbnails.md` in the form of the files there: what was
deployed, the commands run, what was seen, including the count of rows by state a day later so
the backfill's result is on record. Then tell the console's plan, whose milestone 5 waits for
this: the commit that shipped the route and the address of the acceptance file.

Finish the ADR with anything implementation changed, mark this plan completed in
`mori/agent-plans.dhall`, and fill in Outcomes & Retrospective.

Acceptance: `just deployment-render-test` passes, the Labs route returns a picture of a page
published there, and the acceptance file exists.


## Concrete Steps

All commands run from the repository root, `/Users/shinzui/Keikaku/bokuno/hanmoto` on the
author's machine, inside the development shell the repository's `flake.nix` provides.

Commit after each milestone and at sensible points within one. Every commit message follows
Conventional Commits and ends with both trailers:

```text
feat(renderer): render a stored revision to a 640x400 WebP

ExecPlan: docs/plans/33-render-store-and-serve-a-thumbnail-of-each-revision.md
Intention: intention_01ma0zq38ze2e96wd1ex59fcrw
```

### Milestone 1

First add a `--capture-self-test` diagnostic to `hanmoto-renderer`. It runs the
fixture, isolation, timeout and recovery checks using the production driver without
storage credentials or a public listening port. Add the shared image inputs described in
milestone 5 now. Use a local Apple container with an x86_64 Linux build when supported.
Run these from the repository root after including the new sources in the flake.

```bash
mkdir -p .dev
nix build .#packages.x86_64-linux.dockerImage --no-link
nix run .#packages.x86_64-linux.dockerImage.copyTo -- docker-archive:.dev/hanmoto.tar:hanmoto:thumbnail-test
container image load --input .dev/hanmoto.tar
container run --arch amd64 --rm --cpus 1 --memory 1g --user 65532:65532 \
  --entrypoint /bin/hanmoto-renderer hanmoto:thumbnail-test --capture-self-test
```

Require exit zero and a report of the browser version, sandbox checks, namespace
isolation, fixture colors, timeout cleanup and successful next render. Check the
driver's network namespace differs from the parent's and has no external interface.
Have the driver try a parent-owned test listener on loopback directly, outside browser
routing. Require zero hits and a successful parent control request. Check Chromium's
actual launch arguments for sandbox-disabling switches and verify its renderer process
sandbox with Linux process diagnostics. A successful image alone proves neither.
If emulation prevents a representative run, repeat on native x86_64 Linux and record
which environment passed. Repeat this command on the release candidate.

Add this recipe to `justfile`. Let Playwright choose the exact installed shell for its
version. Use a test-only entry point built from the renderer library for macOS fixtures
and keep it out of the deployment image.


```just
# Render real and hostile pages with a headless Chromium.
renderer-test:
    #!/usr/bin/env bash
    set -euo pipefail
    export PLAYWRIGHT_BROWSERS_PATH="$PWD/.dev/hanmoto-browser/browsers"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    export HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright-core/index.mjs"
    export HANMOTO_CAPTURE_SCRIPT="$PWD/hanmoto-server/renderer/capture.mjs"
    cabal test hanmoto-server:hanmoto-server-renderer
```

Run the checks:

```bash
just gateway-test
just browser-isolation-test
just renderer-test
```

The suites end with a line like this, with the suite's name:

```text
1 of 1 test suites (1 of 1 test cases) passed.
```

Then look at the picture the suite saved:

```bash
file .dev/renderer-test-architecture.webp
open .dev/renderer-test-architecture.webp
```

```text
.dev/renderer-test-architecture.webp: RIFF (little-endian) data, WebP image, ICC profile, 640x400
```

On Linux with the packaged runtime paths set, start the renderer against a directory holding a published
revision, such as the `HANMOTO_STORAGE_ROOT` of a development server, with `ROOT`, `PUB` and
`REV` set to that directory and the revision's two identifiers. Stop it with the process
identifier saved when it was started, never by name:

```bash
export HANMOTO_RENDERER_TOKEN="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')"
HANMOTO_RENDERER_FS_ROOT="$ROOT" HANMOTO_RENDERER_PORT=8082 \
  "$(cabal list-bin exe:hanmoto-renderer)" & echo $! > .dev/renderer.pid
curl -fsS --retry 12 --retry-connrefused --retry-delay 1 http://127.0.0.1:8082/health/ready
curl -sS -o .dev/thumbnail.webp -w '%{http_code} %{content_type} %{size_download}\n' \
  -H "Authorization: Bearer $HANMOTO_RENDERER_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"publication\":\"$PUB\",\"revision\":\"$REV\"}" http://127.0.0.1:8082/render
kill "$(cat .dev/renderer.pid)"
```

Expected, with a size that depends on the page:

```text
200 image/webp 23926
```

### Milestone 2

The recipe to add:

```just
thumbnail-store-test:
    cabal test hanmoto-server:hanmoto-server-thumbnails
```

```bash
just publish-recovery-test
just thumbnail-store-test
just test
```

To look at the queue of a running development database:

```bash
psql "$DATABASE_URL" -c "SELECT state, count(*) FROM hanmoto.revision_thumbnails GROUP BY state"
```

### Milestone 3

```bash
just openapi
git diff --stat docs/openapi.json
just management-test
just openapi-check
just docs-check
```

The diff of `docs/openapi.json` must contain the new path with a 200 answer of type
`image/webp`, and the new code in the problem list if the document enumerates codes:

```text
"/v1/publications/{publication}/revisions/{revision}/thumbnail"
"operationId": "getRevisionThumbnail"
```

### Milestone 4

The recipe to add, modelled on `interface-test`:

```just
# Publish a page and fetch its thumbnail through the real server, renderer and browser.
thumbnail-test:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-renderer exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    if [[ "$(uname -s)" == Darwin ]]; then
      cabal build test:hanmoto-server-renderer
      export HANMOTO_RENDERER="$(cabal list-bin test:hanmoto-server-renderer)"
      export HANMOTO_RENDERER_FIXTURE_MODE=1
    else
      export HANMOTO_RENDERER="$(cabal list-bin exe:hanmoto-renderer)"
    fi
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    export PLAYWRIGHT_BROWSERS_PATH="$PWD/.dev/hanmoto-browser/browsers"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    export HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright-core/index.mjs"
    export HANMOTO_CAPTURE_SCRIPT="$PWD/hanmoto-server/renderer/capture.mjs"
    python3 -B tests/acceptance/thumbnails.py
```

```bash
just thumbnail-test
# Set HANMOTO_PREVIOUS_SERVER and HANMOTO_PREVIOUS_MIGRATE to the deployed binaries.
just member-upgrade-test
```

The thumbnail script prints one line per check and the saved picture's path, ending like this:

```text
ok  thumbnail is a 640x400 WebP (23926 bytes)
ok  304 for a matching If-None-Match
ok  a stranger gets what the revision route gives
ok  no view_granted activity
ok  a page that never yields has no thumbnail
ok  withdrawn: no thumbnail, no object
saved .dev/thumbnail-acceptance.webp
```

By hand against the same stack, the route looks like this:

```bash
curl -sS -D - -o .dev/t.webp -H "Authorization: Bearer $TOKEN" \
  "$BASE/v1/publications/$PUB/revisions/$REV/thumbnail"
```

```text
HTTP/1.1 200 OK
Content-Type: image/webp
ETag: "5f2c1d0a9b7e4c3d8a6f0e1b2c3d4e5f"
Cache-Control: private, no-cache
```

### Milestone 5

Repeat the Linux smoke test from milestone 1. Extend `deployment-render-test` in
`justfile` to build and export `HANMOTO_RENDERER` alongside the gateway and server.
Check the default configuration and the renderer-enabled variant.

```bash
just deployment-render-test
```

Then deploy as `docs/user/deploy-on-nagare.md` describes, with the new variables set.


## Validation and Acceptance

The feature is accepted when all of the following can be observed. The first six are the
criteria the console's plan asks for, restated; the last two are this repository's own.

After the architecture fixture is published on an idle stack,
`GET /v1/publications/{publication}/revisions/{revision}/thumbnail`
with the publisher's token answers 200 within a minute with a 640×400 WebP of at most 262,144
bytes that shows the entry page as a reader sees it, and an `ETag`. The same request with that
`ETag` in `If-None-Match` answers 304 without a body. `just thumbnail-test` checks both.

A caller who cannot read the revision gets the same status and problem code from this route as
from `GET …/revisions/{revision}`, whether or not a thumbnail exists.
`just management-test` checks a stranger, a reader without history permission, and a
withdrawn revision.

Neither rendering nor serving writes a `view_granted` activity entry or reports a Kansoku page
view. The renderer never contacts the gateway, and `just thumbnail-test` reads the activity
feed after fetching. An administrator without a role of their own gets
`404 thumbnail_unavailable`.

Withdrawing a revision or erasing a publication removes its row at once and its object
through the cleanup queue, which the API retries every minute. `just publish-recovery-test`
checks rows, objects, the retry and the sweep.

Page scripts receive only the revision's content, with no credentials. The driver has
no external network route on Linux. The milestone 1 tests check the entry, asset pixels,
script timing, sandbox, network isolation, bounded memory and cleanup after a timeout.
An error document, navigation away or endless script produces no thumbnail. Publishing
does not wait for rendering. Only the pending row is added to the publish transaction.

Revisions published before the feature get thumbnails: the migration queues them, and the
upgrade journey checks a `pending` row exists after upgrading. `docs/openapi.json` describes
the route and `just openapi-check` passes.

With no renderer configured, existing tests pass. New revisions answer
`404 thumbnail_unavailable` and existing ready pictures remain readable.

On Nagare the renderer becomes ready with Chromium's sandbox on, and the Labs deployment
serves a thumbnail of a page published there.

Exercise the browser in the Linux image at the start of milestone 1, the binary
OpenAPI route at the start of milestone 3 and the actual pod before enabling rendering.

Run before calling the plan complete:

```bash
just format
just test
just browser-isolation-test
just renderer-test
just thumbnail-test
just member-upgrade-test
just openapi-check
just docs-check
just deployment-render-test
```


## Idempotence and Recovery

The migration only creates two tables and inserts rows with `ON CONFLICT DO NOTHING`.
Nothing existing is altered, and the `hanmoto-migrate` program applies each file once.
Rolling the feature back needs no schema change: unset `HANMOTO_RENDERER_URL` and
`HANMOTO_RENDERER_TOKEN` and the capture worker stops. Cleanup continues and the route
keeps serving pictures already stored.

Every worker step can be repeated. A claim that is never finished becomes due again when its
`next_attempt_at` passes. Storing replaces a stale object before creating the new one. A
picture is rendered again only while its row is `pending`. To render a revision again on
purpose, for example after fixing fonts, set its row back:

```bash
psql "$DATABASE_URL" -c "UPDATE hanmoto.revision_thumbnails SET state = 'pending', attempts = 0, next_attempt_at = clock_timestamp(), failure = NULL WHERE state = 'failed'"
```

Do not set `ready` rows back with a bare statement like that on a live system: it leaves the
old object in place until the next store replaces it, which is correct, but callers get 404
in between. That is acceptable for a deliberate re-render of everything and worth knowing.

Deleting is safe to repeat: a queued deletion whose object is already gone removes its queue
row. If cleanup fails after a withdrawal, the caller sees the existing `CleanupPending`
behaviour and the API's once-a-minute loop finishes it when storage answers again.

The renderer keeps nothing between requests. If it is stopped mid-render the API times out and
gives the attempt back. Each render's temporary directory is removed even when the browser is
killed; write that with `bracket` or `withSystemTempDirectory`.

Background processes started by hand are stopped with the process identifier saved when they
were started, as in Concrete Steps. The acceptance script stops what it starts, the way
`standalone_stack.py` does for the other programs.

If either isolation check fails, keep the renderer disabled and preserve the pending
queue. Retry the same self-test after the runtime is fixed. No production fallback
may disable the sandbox or run a browser in the parent's network namespace.


## Interfaces and Dependencies

### The public route

```text
GET /v1/publications/{publication}/revisions/{revision}/thumbnail
Authorization: Bearer <token>
If-None-Match: "<etag>"                (optional)

200  Content-Type: image/webp
     ETag: "<32 hexadecimal characters>"
     Cache-Control: private, no-cache
     body: 640x400 WebP, at most 262144 bytes
304  ETag, Cache-Control; no body
401  problem document, as every /v1 route
403  problem document, where GET …/revisions/{revision} answers 403
404  problem document: the codes GET …/revisions/{revision} uses, or thumbnail_unavailable
503  problem document: storage_unavailable, database_unavailable, authorization_unavailable
```

The intended declaration in `Hanmoto.Api.Publication`, to be adjusted to what the first step
of milestone 3 finds:

```haskell
data WebP

instance Accept WebP where
  contentType _ = "image" // "webp"

newtype ThumbnailBytes = ThumbnailBytes ByteString

data ThumbnailOutcome
  = ThumbnailFound !Text !ThumbnailBytes   -- the ETag, with its quotes, and the image
  | ThumbnailNotModified !Text
  | ThumbnailProblem !Problem              -- status taken from the problem

thumbnail ::
  mode
    :- "revisions"
      :> Capture "revision" Text
      :> "thumbnail"
      :> Credentials (Header "If-None-Match" Text :> MultiVerb 'GET '[WebP, ProblemJson] ThumbnailResponses ThumbnailOutcome)
```

### The call between the API and the renderer

```text
POST /render
Authorization: Bearer <renderer token>
Content-Type: application/json

{"publication": "pub_…", "revision": "rev_…"}

200  image/webp, the picture
401  missing or wrong bearer
404  {"code": "revision_unavailable"}          the manifest is not in storage
400  invalid identifiers or malformed request
413  request too large
422  {"code": "render_failed", "detail": "timeout" | "navigation" | "entry" | "exit" | "limit" | "too_large" | "dimensions"}
503  {"code": "storage_unavailable"}           storage could not be read
503  {"code": "renderer_unavailable"}          busy or not ready

GET /health/live     200 always
GET /health/ready    200 once the start-up self-test has passed
```

### Settings

For `hanmoto-server`, both or neither: `HANMOTO_RENDERER_URL`, the renderer's origin, such as
`http://hanmoto-renderer:8082`; `HANMOTO_RENDERER_TOKEN`, 32 random bytes in unpadded
base64url.

For `hanmoto-renderer`: `HANMOTO_RENDERER_TOKEN`, the same value; `HANMOTO_RENDERER_PORT`,
default 8082, and `HANMOTO_RENDERER_CONCURRENCY`, initially 1. Require exactly one of
`HANMOTO_RENDERER_FS_ROOT`, `HANMOTO_RENDERER_BUCKET` or
`NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND=gcs` with
`NAGARE_BUCKET_HANMOTO_PUBLICATIONS_NAME`. Supply absolute paths for
`HANMOTO_CAPTURE_SCRIPT`, `HANMOTO_PLAYWRIGHT_MODULE` and `HANMOTO_RENDERER_CHROMIUM`
in the image wrapper. Development tests use Playwright's installed browser when the
last setting is absent. The driver receives those paths from the parent, never the
renderer environment.


### Browser isolation and capture protocol

Run one Node process per render. On Linux use the following argument vector with
absolute executable paths, no shell and a private working directory. The launcher
creates a new user namespace mapping the current non-root identity, a network
namespace with only an inactive loopback device and a process namespace whose descendants
die when its first process exits. Use [the unshare manual](https://man7.org/linux/man-pages/man1/unshare.1.html)
for the launcher semantics. A network namespace isolates network devices and
routes. It does not hide files. Treat the Haskell parent and Node driver as trusted
code. Chromium's sandbox remains essential because the parent holds read-only storage
authority. Close unrelated descriptors and never expose a file URL or browser control
endpoint to page code.

```text
unshare --map-current-user --net --pid --fork --kill-child -- node capture.mjs <module> <browser>
```

Use newline-delimited UTF-8 JSON control messages on the pipes. Send the encoded
entry URL first. The driver writes one request at a time with method and path.
The parent replies with status, headers and byte count followed immediately by
exactly that many raw bytes on the same pipe. Finish with either a failure code
or an image length followed by raw WebP bytes on standard output. Limit control
lines to 64 KiB, bound the queue to 4,000 requests, and reject truncated frames or extra output.
Use the manifest limits for distinct file bytes, cache repeated reads within the
job and bound total requests and transfers (start at 4,000 requests and 200 MB).
Reject an overrun with `limit`. Capture never writes authored paths to disk.

Use the [Playwright launch options](https://playwright.dev/docs/api/class-browsertype#browser-type-launch)
with `chromiumSandbox: true` explicitly. The default disables this protection.
Use a fresh browser context with a 1280×800 viewport, device scale 1, scripts on,
service workers blocked, no downloads and no bypass of content policy. Hide scrollbars.
Use Playwright's control pipe and expose no debugging port.

Install `context.route("**/*", handler)` before opening the page. Answer requests
using `route.fulfill` from the parent. Abort unknown origins, credentials in URLs,
wrong ports or paths outside `https://render.invalid/~g/render/`. Never continue to
the network. Percent-encode each segment of the entry path separately. Allow exactly
one main document GET at the resulting URL. Mark the job failed on further document
requests, a different committed main document, popup, crash or download, even when
the request was blocked. Track navigation events throughout capture. Allow fragment
changes within the same document. Preserve the browser's normal inline, data and
blob behavior subject to the gateway policy.

Require `page.goto` to reach `load` within ten seconds with a 200 HTML response
from that exact entry. Reject a null response, redirects and error pages. Wait three
real seconds using a driver timer for asynchronous scripts. Then wait for
`document.fonts.ready`, decoding of visible images and two animation frames. Treat
a failed declared visible asset as a failed capture. The hard deadline covers every
wait. Do not require network silence or stopped animations. A page can keep a clock
running. Recheck the document, failure flag and URL before and after capture. Ignore
the fragment, scroll to the top before the final frames and capture only the viewport.

```javascript
const session = await context.newCDPSession(page)
const { data } = await session.send("Page.captureScreenshot", {
  format: "webp", quality: 80, fromSurface: true, captureBeyondViewport: false,
  clip: { x: 0, y: 0, width: 1280, height: 800, scale: 0.5 }
})
const bytes = Buffer.from(data, "base64")
```

Check the actual dimensions and size. Reject an oversized result with `too_large`.
Only return 200 after a complete successful exchange, clean exit and valid bytes.
The parent enforces a 20-second wall deadline independent of page code, including
launch and asset reads. On cancellation, timeout or protocol failure close pipes,
terminate the owned launcher, force termination if necessary, reap it and remove
the private directory before releasing the slot. Verify descendant cleanup even if
the browser detached from the driver's process group. For macOS fixture tests use
a driver watchdog that closes its own browser and verify teardown independently.


### The schema

```sql
CREATE TABLE hanmoto.revision_thumbnails (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    state text NOT NULL DEFAULT 'pending',
    requested_at timestamptz NOT NULL,
    claim_id text,
    attempts integer NOT NULL DEFAULT 0,
    next_attempt_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    failure text,
    generation text,
    digest text,
    bytes bigint,
    rendered_at timestamptz,
    PRIMARY KEY (publication_id, revision_id),
    CONSTRAINT revision_thumbnails_state CHECK (state IN ('pending', 'ready', 'failed')),
    CONSTRAINT revision_thumbnails_ready CHECK (
        state <> 'ready'
        OR (generation IS NOT NULL AND digest IS NOT NULL AND bytes IS NOT NULL AND rendered_at IS NOT NULL)
    )
);
CREATE INDEX revision_thumbnails_due ON hanmoto.revision_thumbnails (requested_at DESC) WHERE state = 'pending';

CREATE TABLE hanmoto.thumbnail_cleanup (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    PRIMARY KEY (publication_id, revision_id)
);

INSERT INTO hanmoto.revision_thumbnails (publication_id, revision_id, requested_at)
SELECT r.publication_id, r.revision_id, r.published_at
FROM hanmoto.publication_revisions r
JOIN hanmoto.publish_attempts a ON a.revision_id = r.revision_id AND a.committed AND NOT a.expired
WHERE r.withdrawn_at IS NULL
ON CONFLICT DO NOTHING;
```

`publish_attempts.expired` is set for every attempt of an erased publication, which is how the
last statement leaves erased publications out. If it queues a revision whose manifest is gone
anyway, the renderer answers 404 and the row becomes `failed`; nothing is served.

### Haskell interfaces

In `hanmoto-core/src/Hanmoto/Publication/Thumbnail.hs`:

```haskell
thumbnailWidth, thumbnailHeight :: Int          -- 640, 400
maxThumbnailBytes :: Word64                     -- 262144
webpDimensions :: ByteString -> Maybe (Int, Int)
validThumbnail :: ByteString -> Bool            -- WebP, 640x400, within the limit

newtype RendererToken
rendererToken :: Text -> Maybe RendererToken
rendererAuthorization :: RendererToken -> ByteString
verifyRendererAuthorization :: RendererToken -> ByteString -> Bool
```

`webpDimensions` requires `RIFF` at offset 0 and `WEBP` at offset 8 and then reads by the
four characters at offset 12. For `VP8X`: width is one plus the 24-bit little-endian number at
offset 24, height one plus the number at offset 27. For `VP8 ` (with a trailing space): the
bytes at offsets 23 to 25 must be `9d 01 2a`, width is the 16-bit little-endian number at
offset 26 masked with `0x3fff`, height the one at offset 28 masked the same. For `VP8L`: the
byte at offset 20 must be `2f`, and with `b` the 32-bit little-endian number at offset 21,
width is `(b .&. 0x3fff) + 1` and height `((b shiftR 14) .&. 0x3fff) + 1`. Chromium writes the
first form; that branch was checked against real captures.

In `hanmoto-core/storage/Hanmoto/Publication/Storage.hs`:

```haskell
thumbnailKey :: PublicationId -> RevisionId -> ObjectKey    -- thumbnails/<pub>/<rev>.webp
```

In `hanmoto-core/storage/Hanmoto/Publication/Storage/Thumbnail.hs`:

```haskell
data ThumbnailClaim = ThumbnailClaim {publication :: !PublicationId, revision :: !RevisionId, attempt :: !Int, claimId :: !Text}
data StoredThumbnail = StoredThumbnail {generation :: !Generation, digest :: !Text, bytes :: !Word64}

claimThumbnail :: (PublicationEffects es) => Publisher -> Text -> Eff es (Maybe ThumbnailClaim)  -- fresh claim ID
storeThumbnail :: (PublicationEffects es) => Publisher -> ThumbnailClaim -> ByteString -> Eff es (Either PublishFailure Bool)
failThumbnail :: (Store :> es) => ThumbnailClaim -> Text -> Eff es ()
returnThumbnail :: (Store :> es) => ThumbnailClaim -> Eff es ()
readThumbnail :: (Store :> es) => PublicationId -> RevisionId -> Eff es (Maybe StoredThumbnail)
cleanThumbnails :: (PublicationEffects es) => Publisher -> Maybe PublicationId -> Eff es (Either PublishFailure Int)
```

`storeThumbnail` returns `False` when the row was gone, no longer `pending` or claimed again.
`cleanThumbnails` deletes queued objects, for one publication or, given `Nothing`, for up to
100 queue rows, and returns how many it finished.

In `hanmoto-server/gateway/Hanmoto/Gateway/Content.hs`:

```haskell
requestedFile :: Manifest -> [Text] -> Maybe ManifestFile
embeddableAsset :: Text -> Bool
contentHeaders :: [Text] -> Maybe Text -> ByteString -> ByteString -> ResponseHeaders
representationHeaders :: ManifestFile -> Bool -> ResponseHeaders
```

In `hanmoto-server/renderer/Hanmoto/Renderer.hs` and its two neighbours:

```haskell
data Driver = Driver {script :: !FilePath, playwright :: !FilePath, chromium :: !(Maybe FilePath)}
data RendererSettings = RendererSettings
  { reader :: !ObjectReader, token :: !RendererToken, driver :: !Driver, concurrency :: !Int, maxManifestBytes :: !Word64 }
data RenderFailure = RevisionUnavailable | StorageUnavailable | RendererUnavailable | RenderFailed !Text

mkRenderer :: RendererSettings -> IO Application
renderRevision :: RendererSettings -> PublicationId -> RevisionId -> IO (Either RenderFailure ByteString)
resolveAsset :: Manifest -> [Text] -> Maybe ManifestFile  -- validated path below the fixed prefix
capture :: Driver -> ObjectReader -> Manifest -> IO (Either RenderFailure ByteString)
```

In `hanmoto-server/src/Hanmoto/Server/Thumbnails.hs`:

```haskell
data ThumbnailWorker = ThumbnailWorker
  { publisher :: !Publisher, database :: forall a. Eff DatabaseEffects a -> IO (Either StoreError a),
    manager :: !Http.Manager, renderer :: !Http.Request, token :: !RendererToken }

renderPending :: ThumbnailWorker -> IO Int      -- one pass; how many rows it handled
runThumbnailWorker :: ThumbnailWorker -> IO a   -- a pass every five seconds, forever
```

### Dependencies

Use `process` for the launcher and pipes, `temporary` for the private directory,
`unix` for termination and `warp` for the renderer's HTTP API and test servers.
`hanmoto-server/hanmoto-server.cabal` already uses these test patterns. Before
choosing bounds or pins, look up sources with Mori and verify current package
registry releases and upstream tags.

Use the project's existing Playwright installation for development. Package Node,
the Playwright core module, matching headless shell and `unshare` from util-linux
in the Linux build. Start from the pinned package set's `playwright-driver` and
`playwright-driver.components.chromium-headless-shell`. Verify the actual module
entry point and executable at build time, compare the driver's expected browser
revision with the packaged shell and fail the build on mismatch. If the driver
only exports a CLI, package its matching `playwright-core` module explicitly.
No downloads on startup. Record versions with the smoke result and rerun it on
browser upgrades. Follow the [Playwright container guidance](https://playwright.dev/docs/docker)
for non-root sandbox requirements. Keep the runtime patched before handling
untrusted pages.

The console's side of the contract is
`mori://shinzui/hanmoto-ui/plans/9-show-publication-thumbnails-that-hanmoto-renders-and-stores`.
Its client is generated from `docs/openapi.json` by `mori://shinzui/hanmoto-ts-client`; that
generator parses every answer as JSON today, so the console fetches this route directly. A
change to the route's shape after milestone 3 must be told to that plan.


**Revision note (2026-12-17).** Replaced CLI-only capture after reproducing successful
screenshots of error pages. Added visual and isolation checks, moved the shared-image
proof to milestone 1 and guarded queue claims against late results. The console route,
image contract and five milestones are unchanged.
