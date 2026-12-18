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
---

# Render, store and serve a thumbnail of each revision

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

People find a publication in a list by its title today, and titles are often alike. After this
change every revision has a small picture of the top of its entry page, a **thumbnail**, and a
client such as the web console can show it next to the title so a person recognizes the page
at a glance.

Hanmoto takes the picture itself, once, shortly after a revision is published. It keeps the
picture with the revision's other bytes, serves it only to callers who may read that revision,
and deletes it when the revision is withdrawn or the publication is erased. A client gets it
with one request:

```text
GET /v1/publications/{publication}/revisions/{revision}/thumbnail
```

The answer is a 640×400 WebP image with an `ETag`, or `404` with the problem code
`thumbnail_unavailable` while no picture exists. You can see it working by publishing a page
with the `hanmoto` command, waiting a few seconds, and saving that URL to a file with `curl`:
the file opens as a picture of the page you published.

The console that asked for this is planned in
`mori://shinzui/hanmoto-ui/plans/9-show-publication-thumbnails-that-hanmoto-renders-and-stores`.
That plan builds against the route above and turns its feature on once this plan is deployed.


## Progress

- [ ] Milestone 1: the renderer turns a stored revision into a picture. `just renderer-test`
      passes and leaves `.dev/renderer-test-architecture.webp`, a 640×400 picture of
      `docs/artifacts/hanmoto-architecture.html` that a person can open.
- [ ] Milestone 2: Hanmoto queues, stores and deletes thumbnails. Publishing queues one, the
      API's worker stores the renderer's answer in publication storage, and withdrawing or
      erasing removes the row and the object. `just publish-recovery-test` and
      `just thumbnail-store-test` pass.
- [ ] Milestone 3: callers read a thumbnail through the management API. The route answers 200,
      304, 401 and 404 as specified, the OpenAPI document describes it, and
      `just management-test` and `just openapi-check` pass.
- [ ] Milestone 4: the whole path works on one machine with real programs.
      `just thumbnail-test` publishes a page, fetches its thumbnail, and sees it disappear on
      withdrawal.
- [ ] Milestone 5: the renderer runs on Nagare with the browser's sandbox on, and the owner
      has accepted thumbnails on the Labs deployment in a dated file under `docs/acceptance/`.


## Surprises & Discoveries

Document unexpected behaviors, bugs, optimizations, or insights discovered during
implementation. Provide concise evidence. Friction with the tools, documents, and processes
used to do the work belongs in the friction log (see FRICTION.md); cite an entry's FRIC-N
handle here only when it also changed the plan.

(None yet.)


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
  need a view grant per picture, which writes a `view_granted` activity entry for
  administrators and counts a Kansoku page view, and it would keep copies that Hanmoto's
  erasure cannot reach. The API calls the renderer, instead of the renderer polling the API,
  because then the renderer needs no credential for the API and no knowledge of the queue; it
  is a function from a revision to a picture.
  Date: 2026-12-16

- Decision: The renderer reads publication storage with a read-only grant and serves the
  revision's files to the browser itself, on a loopback port, with the gateway's response
  headers. It does not load the page through the public gateway with a view grant, and the
  API does not send it the files.
  Rationale: Loading through the gateway would need a grant for a caller that is not a person,
  a change to the gateway so the load is not counted as a page view, a path from the browser
  to a public host, and HTTPS in every test. Sending the files would move up to 100 MB per
  revision to draw one screen. Reading storage directly needs none of that and lets the
  browser be cut off from every address except one loopback port. The cost is that the
  renderer holds the same read access to all publications that the gateway holds. That is an
  existing trust level in this system, and the renderer adds a browser sandbox between page
  scripts and that access.
  Date: 2026-12-16

- Decision: The renderer drives Chromium through its command line (`--screenshot`), one
  process per picture, started from Haskell. It never passes `--no-sandbox`. The browser is
  given a proxy that does not exist and a bypass list naming only the loopback port that
  serves the revision.
  Rationale: The command line alone produced the wanted picture in 0.2 to 0.5 seconds in the
  experiments recorded under Context and Orientation, so no Node.js driver, WebSocket client
  or long-lived browser is needed. One process per picture means no state is shared between
  publications and a stuck page is ended by killing its process. With the proxy flags a page
  could reach nothing but the revision's own files; without the bypass list a page script
  could navigate to another loopback listener and to link-local addresses, where cloud
  metadata servers live.
  Date: 2026-12-16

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
  on publications where they hold no role of their own. This is the owner's call to change:
  the alternative is to delete one check in the handler, and the console shows whatever the
  route returns.
  Date: 2026-12-16

- Decision: One picture per revision: the top 1280×800 CSS pixels of the entry page, scaled to
  640×400, WebP, at most 262,144 bytes, never rendered again once stored.
  Rationale: Revisions are immutable, so the picture never goes stale and its `ETag` never
  changes. These are the numbers the console plan builds against. 1280×800 is a common laptop
  viewport, and half scale keeps headings readable at 24 KB.
  Date: 2026-12-16


## Outcomes & Retrospective

Summarize outcomes, gaps, and lessons learned at major milestones or at completion.
Compare the result against the original purpose. Cite the friction entries recorded under
this plan by handle with their triage outcome. Before marking the plan complete,
distill durable project context from the Decision Log, Surprises & Discoveries, and
this section into docs/adr/. Keep task-local execution details here.

(To be filled during and after implementation.)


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

The page's scripts run, but in a sandbox with no origin of its own, and they can load nothing
except the revision's own files. `serveFile` in the same module adds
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

All of this was measured on 2026-12-16 on macOS with the headless Chromium that Playwright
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

A proxy that does not exist cuts the browser off, but only with the right bypass list.
With `--proxy-server=http://127.0.0.1:9` alone, a page could still open any loopback port and
`localhost`, a script could navigate the page to another loopback listener, and the link-local
address `169.254.169.254` was attempted directly. With
`--proxy-bypass-list=<-loopback>;127.0.0.1:<port>` added, where `<port>` is the server holding
the revision, the page loaded and every other target failed at the proxy: another loopback
port, `localhost`, the link-local address, a private address and a public name. A page whose
script navigated to another loopback listener produced a blank picture, not that listener's
content.

The package set this repository pins has what a Linux image needs, for `x86_64-linux`:
`playwright-driver.components.chromium-headless-shell` (Playwright 1.61.1), `chromium` 152,
and `noto-fonts-cjk-sans`. Whether Chromium's sandbox starts inside a Nagare pod was not
tested and is the main risk of milestone 5.

### The design in one page

A new table, `hanmoto.revision_thumbnails`, has one row per revision that should have a
picture, in state `pending`, `ready` or `failed`. Publishing inserts a `pending` row in the
committing transaction. A migration inserts rows for revisions that already exist.

A loop inside `hanmoto-server` claims a few due rows at a time and, for each, sends
`POST /render` with the two identifiers to `hanmoto-renderer`. The renderer reads the manifest
from storage, starts a web server on a free loopback port that serves that one revision's
files with the gateway's headers, runs one Chromium process against it with the flags above,
and returns the WebP. The API checks the bytes, writes them to
`thumbnails/<publication>/<revision>.webp`, and marks the row `ready` with the object's
generation and a digest. A page that fails is retried with growing delays up to five times
and then marked `failed`.

Withdrawing a revision or erasing a publication deletes the rows in the committing
transaction and queues the objects for deletion, exactly as manifests are handled.

The route reads the row. A `ready` row answers 200 with the object's bytes, or 304 when the
caller already has that `ETag`. Anything else answers `404 thumbnail_unavailable`.

When no renderer is configured, rows stay `pending` and the route answers 404. Nothing else
changes, so the feature can ship dark.


## Plan of Work

### Milestone 1: the renderer turns a stored revision into a picture

At the end of this milestone a new program, `hanmoto-renderer`, answers `POST /render` with a
WebP of a revision it finds in storage. Nothing else in Hanmoto uses it yet. It is verified on
its own with a real browser.

Start with the decision record. Write
`docs/adr/021-render-thumbnails-in-an-isolated-worker-and-store-them-beside-manifests.md` in
the form of the existing ADRs: a title line `# ADR 021. …`, `Status accepted, <date>.`, then
`## Context`, `## Decision` and `## Consequences`. Its content is this plan's Decision Log.
This plan is already listed in `mori/agent-plans.dhall` as `planned`, because the console plan
refers to it by its `mori://` address. Replace that entry with an `AgentPlans.ExposedPlan`
whose status is `AgentPlans.PlanStatus.InProgress`, following the two `InProgress` entries at
the end of that list.

Share the gateway's content rules so the renderer cannot drift from them. Create
`hanmoto-server/gateway/Hanmoto/Gateway/Content.hs` in the `content-gateway` library and move
three things from `Hanmoto.Gateway` into it: `requestedFile`, `embeddableAsset`, and the
header builder, renamed `contentHeaders` and changed to take the list of frame ancestors as
text instead of the whole `GatewaySettings`. Add a function `representationHeaders` that
returns the per-file headers `serveFile` computes today (content type, the two cross-origin
headers for embeddable assets and JSON). `Hanmoto.Gateway` imports them and behaves exactly as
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
`test-suite hanmoto-server-renderer` with `main-is: RendererTest.hs`. The library has three
modules.

`Hanmoto.Renderer.Content` builds the loopback web application for one revision. It serves
`GET` and `HEAD` for `/~g/render/<path>` when `requestedFile` finds the path in the manifest,
streams the blob with `readBlob`, and answers 404 for everything else. The fixed prefix
`/~g/render/` mirrors the gateway's `/~g/<grant>/` so that a page with a link starting at `/`
breaks in the thumbnail the same way it breaks for a reader. Headers come from
`contentHeaders` with the frame ancestors `'none'` and the origin `http://127.0.0.1:<port>`.

`Hanmoto.Renderer.Chromium` runs the browser. A pure function builds the argument list, so a
test can state it exactly. The list is the one under Interfaces and Dependencies. The process
is started with `System.Process` in its own process group, with an environment that contains
only `HOME`, `TMPDIR`, `PATH` and `FONTCONFIG_FILE`, so the renderer's token and storage
credentials are not in the browser's environment. Each run gets a fresh temporary directory
for the profile and the output file, removed afterwards. If the process has not exited after
20 seconds the whole group is killed. The result is the file's bytes when the process exited
with status 0 and the file is a WebP of exactly 640×400 and at most 262,144 bytes; otherwise a
failure naming which check failed.

`Hanmoto.Renderer` is the HTTP application: `POST /render` with the bearer check, a JSON body
naming the publication and revision, and the answers listed under Interfaces and Dependencies.
For each request it reads the manifest, starts the content application with Warp's
`withApplication` (which binds a free loopback port and passes it to a callback), and runs the
browser against the entry page. A semaphore limits concurrent renders to the configured
number, one by default. `GET /health/live` always answers 200. `GET /health/ready` answers 200
only after a self-test at start: the renderer renders a page it holds in memory through the
same path and requires a 640×400 WebP. If the self-test fails the program logs the browser's
standard error and exits with a non-zero status. This is how a host where Chromium's sandbox
cannot start is detected; the renderer never works around it with `--no-sandbox`.

`hanmoto-server/renderer-app/Main.hs` reads the settings with Settei exactly as
`gateway-app/Main.hs` does, including the same three ways to name storage (a filesystem root,
a bucket name, or the platform's bucket variables), and uses `readOnlyStorageScope` for
Google credentials.

The test suite has two parts. Tests that need no browser always run: the argument list, the
content application's status codes and headers against a manifest in a temporary directory,
the bearer check, and `webpDimensions` on bytes built in the test. Tests that need a browser
run when `HANMOTO_RENDERER_CHROMIUM` names an executable, as the gateway suite runs its
browser test only when `HANMOTO_BROWSER_ENTRY` is set. They publish small revisions into a
temporary directory with `filesystemWriter` and assert on what the renderer returns: an
ordinary page with a stylesheet and an image gives a 640×400 WebP; a page whose script
replaces its heading after a two-second timer is captured after the change (compare with a
render of the same page without the script: the bytes differ); a page whose script navigates
to a second loopback server started by the test does not make that server see a request; a
page with `<img src="http://127.0.0.1:<other port>/…">` likewise; a page with
`for(;;){}` gives the `timeout` failure within 25 seconds; a revision that is not in storage
gives 404. One more browser test publishes `docs/artifacts/hanmoto-architecture.html` as a
one-file revision, renders it through `POST /render` with the bearer, and writes the answer to
`.dev/renderer-test-architecture.webp` (the directory is ignored by Git), so a person can look
at what the renderer produces. Add the recipe `renderer-test` to the `justfile` as written
under Concrete Steps.

Acceptance: `just gateway-test` passes unchanged, `just renderer-test` passes, and the saved
file opens as a picture of the top of the architecture page with its Japanese title drawn in
real glyphs.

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

Claiming is one statement that selects up to the requested number of `pending` rows whose
`next_attempt_at` has passed, newest `requested_at` first, with `FOR UPDATE SKIP LOCKED`, and
in the same statement adds one to `attempts` and moves `next_attempt_at` forward by two
minutes doubled for each earlier attempt. Moving the time at claim is what makes a crashed
worker harmless: the row becomes due again by itself.

Storing runs inside `withPublicationLock`. It checks that the row still exists and is
`pending`, and stops quietly if not. It inspects the object key; if an object is there from an
attempt that died before it could record success, it deletes that generation. It creates the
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
claims up to four rows and handles them one after another. It sends the request to the
renderer with the `http-client` manager the server already has, with a 60-second response
timeout, and acts on the answer. A 200 whose body passes the same three checks the renderer
applies is stored. A 404 marks the row `failed` with the reason `revision_unavailable`. A 422
leaves the row `pending` for its next attempt, or marks it `failed` with the renderer's reason
when this was the fifth attempt. Anything else — the renderer is down, answers 401 or 5xx, or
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
a refused connection, an oversized body and a body with the wrong dimensions. Add the recipe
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
`private, no-store` only to responses that carry no `Cache-Control` of their own.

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
directory, the same token, and `HANMOTO_RENDERER_CHROMIUM`. It adds a person, publishes
`docs/artifacts/hanmoto-architecture.html` with the `hanmoto` command the way
`tests/acceptance/interface-workflows.py` does, and then checks, in order: polling the route
for up to 60 seconds yields 200; the body starts with `RIFF`, has `WEBP` at offset 8, and its
header says 640×400; the size is between 5,000 and 262,144 bytes (a blank picture is far
smaller, so this catches a page that rendered empty); repeating the request with the `ETag`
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

Acceptance: `just thumbnail-test` passes on a development machine and prints the path of the
saved picture; open it and compare it with the page.

### Milestone 5: the renderer runs on Nagare and the owner accepts it

At the end of this milestone the Labs deployment renders thumbnails and the console can turn
its feature on.

Build a second image. In `flake.module.nix`, beside `dockerImage`, add `rendererImage` with
the same builder: the Haskell executables, the certificate bundle, the temporary directory,
a headless Chromium, and fonts. Take the browser from
`pkgs.playwright-driver.components.chromium-headless-shell` and link its executable to
`/bin/chrome-headless-shell` with a small derivation that locates the file inside that one
package at build time, as sketched under Concrete Steps. Set `FONTCONFIG_FILE` to the result
of `pkgs.makeFontsConf` over `noto-fonts`, `noto-fonts-cjk-sans` and
`noto-fonts-color-emoji`; without fonts every page is drawn as empty boxes, and Hanmoto's own
pages contain Japanese. The command is `/bin/hanmoto-renderer`, the user `65532:65532`, the
exposed port 8082. A separate image keeps a browser out of the API's and the gateway's
containers.

Prove the sandbox before touching the deployment. Load the image into a local Linux
container, preferring Apple's `container` tool (`container run --arch amd64 …`), mount a
directory holding a revision published by milestone 4's test, and request a render. The
self-test at start is the proof: the program reaches ready only if Chromium started with its
sandbox. If it does not start, read the browser's error, and decide with evidence: the usual
causes are a container runtime that forbids unprivileged user namespaces or a seccomp profile
that blocks them. Fixing that belongs to the platform. Do not ship a renderer that passes
`--no-sandbox`; record the finding in Surprises & Discoveries and stop for the owner's
decision.

Declare the workload. In `nagare/Buckets.hs` add a `ReadOnly` grant on the publications
bucket for the workload `hanmoto-renderer`, without URL signing. In `nagare/Config.hs` add a
worker modelled on the gateway: its own command, `NoManagedEnv`, the bucket binding, an HTTP
port 8082 with `content = Nothing`, a readiness probe on `/health/ready`, one replica, and
resource limits (start with one CPU and 1 GiB of memory, which bounds what a page can use).
Give the renderer's token to both sides from one dedicated Secret, the way `kansokuEnv` binds
`HANMOTO_ANALYTICS_POLICY_TOKEN` to the API and the gateway, and add
`HANMOTO_RENDERER_URL=http://hanmoto-renderer:8082` to the API's environment. Make all of it
conditional on a new planning variable, `HANMOTO_NAGARE_RENDERER_SECRET`, so a deployment
without it is unchanged. Read the renderer's image name from
`HANMOTO_NAGARE_RENDERER_IMAGE`.

One platform question is open: `nagarectl app deploy` takes a single `--image-resource`, and
this application would have workloads on two images. Check
`mori://shinzui/nagare/docs/user-manual` (`deploying-apps.md`, `workers.md`) and try
`nagarectl app deploy --dry-run` with the new configuration. If Nagare accepts one image per
application only, the choices are to put the browser and fonts into the one image, or to ask
Nagare for per-workload images; record the choice in the Decision Log before proceeding.

Extend `tests/deployment/render.py` to check that the rendered renderer environment is
accepted by `hanmoto-renderer`'s diagnostic mode, as it does for the other two executables,
and that the rendering without the new variable has no renderer. Update
`docs/user/deploy-on-nagare.md` (building and publishing the second image, creating the token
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

The recipe to add to the `justfile`. It keeps the downloaded browser inside `.dev/` so the
test can find it without searching anywhere else:

```just
# Render real and hostile pages with a headless Chromium.
renderer-test:
    #!/usr/bin/env bash
    set -euo pipefail
    export PLAYWRIGHT_BROWSERS_PATH="$PWD/.dev/hanmoto-browser/browsers"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    HANMOTO_RENDERER_CHROMIUM="$(find "$PLAYWRIGHT_BROWSERS_PATH" -type f \( -name chrome-headless-shell -o -name headless_shell \) | head -n 1)"
    test -x "$HANMOTO_RENDERER_CHROMIUM"
    export HANMOTO_RENDERER_CHROMIUM
    cabal test hanmoto-server:hanmoto-server-renderer
```

Run the checks:

```bash
just gateway-test
just renderer-test
```

Both end with a line like this, with the suite's name:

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

To call a renderer by hand, start it against any storage directory that holds a published
revision, such as the `HANMOTO_STORAGE_ROOT` of a development server, with `ROOT`, `PUB` and
`REV` set to that directory and the revision's two identifiers. Stop it with the process
identifier saved when it was started, never by name:

```bash
export HANMOTO_RENDERER_TOKEN="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')"
HANMOTO_RENDERER_FS_ROOT="$ROOT" HANMOTO_RENDERER_PORT=8082 \
  HANMOTO_RENDERER_CHROMIUM="$HANMOTO_RENDERER_CHROMIUM" \
  "$(cabal list-bin exe:hanmoto-renderer)" & echo $! > .dev/renderer.pid
curl -sS -o .dev/thumbnail.webp -w '%{http_code} %{content_type} %{size_download}\n' \
  -H "Authorization: Bearer $HANMOTO_RENDERER_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"publication\":\"$PUB\",\"revision\":\"$REV\"}" http://127.0.0.1:8082/render
kill "$(cat .dev/renderer.pid)"
```

Expected, with a size that depends on the page:

```text
200 image/webp 24508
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
    export HANMOTO_RENDERER="$(cabal list-bin exe:hanmoto-renderer)"
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    export PLAYWRIGHT_BROWSERS_PATH="$PWD/.dev/hanmoto-browser/browsers"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    HANMOTO_RENDERER_CHROMIUM="$(find "$PLAYWRIGHT_BROWSERS_PATH" -type f \( -name chrome-headless-shell -o -name headless_shell \) | head -n 1)"
    export HANMOTO_RENDERER_CHROMIUM
    python3 -B tests/acceptance/thumbnails.py
```

```bash
just thumbnail-test
```

The script prints one line per check and the saved picture's path, ending like this:

```text
ok  thumbnail is a 640x400 WebP (24508 bytes)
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

The derivation that puts the browser on the image's path. The `find` runs during the build,
inside the one package named, and the build fails if the file is not there:

```nix
rendererBrowser = pkgs.runCommand "hanmoto-renderer-browser" { } ''
  mkdir -p $out/bin
  shell=$(find ${pkgs.playwright-driver.components.chromium-headless-shell} -type f \
    \( -name chrome-headless-shell -o -name headless_shell \) | head -n 1)
  test -n "$shell"
  ln -s "$shell" $out/bin/chrome-headless-shell
'';
rendererFonts = pkgs.makeFontsConf {
  fontDirectories = [ pkgs.noto-fonts pkgs.noto-fonts-cjk-sans pkgs.noto-fonts-color-emoji ];
};
```

Build and try the image locally before deploying:

```bash
nix build .#packages.x86_64-linux.rendererImage
nix run .#packages.x86_64-linux.rendererImage.copyTo -- docker-archive:hanmoto-renderer.tar:hanmoto-renderer:local
container image load --input hanmoto-renderer.tar
container run --arch amd64 --rm --publish 8082:8082 --volume "$ROOT:/publications" \
  --env HANMOTO_RENDERER_FS_ROOT=/publications --env HANMOTO_RENDERER_TOKEN="$HANMOTO_RENDERER_TOKEN" \
  hanmoto-renderer:local
```

These `container` subcommands and flags existed in the version installed on 2026-12-16; the
tool is young, so check `container run --help` if one is refused. The image is built for
`x86_64-linux` only, so the build needs a builder for that system, and on Apple silicon the
container runs under emulation, where a browser may be slow or refuse to start. If it does
not start there for a reason that is about emulation and not about the sandbox, repeat the
check on an `x86_64-linux` host before drawing a conclusion. A started renderer logs one line
saying the self-test passed and then answers the `curl` from milestone 1.

```bash
just deployment-render-test
```

Then deploy as `docs/user/deploy-on-nagare.md` describes, with the new variables set.


## Validation and Acceptance

The feature is accepted when all of the following can be observed. The first six are the
criteria the console's plan asks for, restated; the last two are this repository's own.

After a revision is published, `GET /v1/publications/{publication}/revisions/{revision}/thumbnail`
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

Page scripts run without credentials and can reach nothing but the revision's own files.
`just renderer-test` checks that a page cannot make a second loopback server see a request,
by navigation or by a sub-resource, and that a page that loops forever is killed and yields
no picture. Publishing does not wait for rendering: the `pending` row is the only thing the
publish transaction adds.

Revisions published before the feature get thumbnails: the migration queues them, and the
upgrade journey checks a `pending` row exists after upgrading. `docs/openapi.json` describes
the route and `just openapi-check` passes.

With no renderer configured, every existing test passes unchanged and the route answers
`404 thumbnail_unavailable`.

On Nagare the renderer becomes ready with Chromium's sandbox on, and the Labs deployment
serves a thumbnail of a page published there.

The early check of an uncertain interface is the first step of milestone 3: generating the
OpenAPI document for a route that answers an image. The other uncertain interface, the browser
inside a container on the platform, is checked at the start of milestone 5 before any
deployment change.

Run before calling the plan complete:

```bash
just format
just test
just renderer-test
just thumbnail-test
just openapi-check
just docs-check
just deployment-render-test
```


## Idempotence and Recovery

The migration only creates two tables and inserts rows with `ON CONFLICT DO NOTHING`.
Nothing existing is altered, and the `hanmoto-migrate` program applies each file once.
Rolling the feature back needs no schema change: unset `HANMOTO_RENDERER_URL` and
`HANMOTO_RENDERER_TOKEN` and the worker does not start; rows stay as they are and the route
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

If the browser's sandbox cannot start on the platform, stop at that point of milestone 5.
Milestones 1 to 4 remain shipped and inert, which costs nothing.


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
422  {"code": "render_failed", "detail": "timeout" | "exit" | "missing" | "too_large" | "dimensions"}
503  {"code": "storage_unavailable"}           storage could not be read

GET /health/live     200 always
GET /health/ready    200 once the start-up self-test has passed
```

### Settings

For `hanmoto-server`, both or neither: `HANMOTO_RENDERER_URL`, the renderer's origin, such as
`http://hanmoto-renderer:8082`; `HANMOTO_RENDERER_TOKEN`, 32 random bytes in unpadded
base64url.

For `hanmoto-renderer`: `HANMOTO_RENDERER_TOKEN`, the same value; `HANMOTO_RENDERER_PORT`,
default 8082; `HANMOTO_RENDERER_CHROMIUM`, the browser executable, default
`/bin/chrome-headless-shell`; `HANMOTO_RENDERER_CONCURRENCY`, 1 to 4, default 1; and exactly
one way to name storage, `HANMOTO_RENDERER_FS_ROOT`, `HANMOTO_RENDERER_BUCKET`, or the
platform's `NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND` with
`NAGARE_BUCKET_HANMOTO_PUBLICATIONS_NAME`.

### The browser's arguments

In this order, where `<dir>` is the render's temporary directory, `<port>` the content
server's port and `<entry>` the entry page's path with each segment percent-encoded:

```text
--headless
--no-first-run
--no-default-browser-check
--disable-gpu
--disable-dev-shm-usage
--disable-extensions
--disable-background-networking
--disable-component-update
--disable-sync
--disable-breakpad
--mute-audio
--hide-scrollbars
--user-data-dir=<dir>/profile
--window-size=1280,800
--force-device-scale-factor=0.5
--virtual-time-budget=3000
--timeout=10000
--proxy-server=http://127.0.0.1:9
--proxy-bypass-list=<-loopback>;127.0.0.1:<port>
--screenshot=<dir>/thumbnail.webp
http://127.0.0.1:<port>/~g/render/<entry>
```

`<-loopback>` removes Chromium's built-in rule that loopback and link-local addresses skip the
proxy; the second entry then lets exactly one address through. Port 9 is the discard port, on
which nothing listens. The list was run as written on 2026-12-16 and produced the picture
described under Context and Orientation. `--no-sandbox` must never be added.

### The schema

```sql
CREATE TABLE hanmoto.revision_thumbnails (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    state text NOT NULL DEFAULT 'pending',
    requested_at timestamptz NOT NULL,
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
data ThumbnailClaim = ThumbnailClaim {publication :: !PublicationId, revision :: !RevisionId, attempt :: !Int}
data StoredThumbnail = StoredThumbnail {generation :: !Generation, digest :: !Text, bytes :: !Word64}

claimThumbnails :: (Store :> es) => Int -> Eff es [ThumbnailClaim]
storeThumbnail :: (PublicationEffects es) => Publisher -> ThumbnailClaim -> ByteString -> Eff es (Either PublishFailure Bool)
failThumbnail :: (Store :> es) => ThumbnailClaim -> Text -> Eff es ()
returnThumbnail :: (Store :> es) => ThumbnailClaim -> Eff es ()
readThumbnail :: (Store :> es) => PublicationId -> RevisionId -> Eff es (Maybe StoredThumbnail)
cleanThumbnails :: (PublicationEffects es) => Publisher -> Maybe PublicationId -> Eff es (Either PublishFailure Int)
```

`storeThumbnail` returns `False` when the row was gone or no longer `pending`.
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
data RendererSettings = RendererSettings
  { reader :: !ObjectReader, token :: !RendererToken, chromium :: !FilePath, concurrency :: !Int, maxManifestBytes :: !Word64 }
data RenderFailure = RevisionUnavailable | StorageUnavailable | RenderFailed !Text

mkRenderer :: RendererSettings -> IO Application
renderRevision :: RendererSettings -> PublicationId -> RevisionId -> IO (Either RenderFailure ByteString)
revisionApplication :: ObjectReader -> Manifest -> Int -> Application      -- Hanmoto.Renderer.Content; the Int is the port
captureArguments :: FilePath -> Int -> Text -> [String]                    -- Hanmoto.Renderer.Chromium
capture :: FilePath -> Int -> Text -> IO (Either Text ByteString)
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

The renderer uses `process` for the browser, `temporary` or `directory` for the per-render
directory, `unix` to kill a process group, and `warp` 3.4, whose `withApplication` and
`testWithApplication` bind a free loopback port. `process` and `temporary` are already used by
test suites in `hanmoto-server/hanmoto-server.cabal`; the bounds there are the ones to copy.
Before adding or widening any bound, look the package up with `mori` and confirm the released
version, as this workspace's instructions require.

The browser comes from Playwright's download in development and tests (version 1.65.1, as the
other browser recipes use) and from the pinned package set in the image
(`playwright-driver.components.chromium-headless-shell`). The two are different Chromium
builds. The flags used are long-standing ones, but the renderer's start-up self-test and
`just renderer-test` are what actually prove a given build works.

The console's side of the contract is
`mori://shinzui/hanmoto-ui/plans/9-show-publication-thumbnails-that-hanmoto-renders-and-stores`.
Its client is generated from `docs/openapi.json` by `mori://shinzui/hanmoto-ts-client`; that
generator parses every answer as JSON today, so the console fetches this route directly. A
change to the route's shape after milestone 3 must be told to that plan.
