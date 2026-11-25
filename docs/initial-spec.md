---
title: "Hanmoto (版元) — Initial Specification"
type: initial-spec
description: "Publication, revision, storage, serving, sharing, authorization, integration, and initial acceptance requirements for Kikan's publication service."
status: specification; implementation pending
origin: mori://shinzui/hanmoto
links:
  - mori://shinzui/hanmoto/docs/readme
  - mori://shinzui/kikan/docs/hanmoto-publication-boundary
  - mori://shinzui/kikan/okf/use-cases/concepts/UC-42
  - mori://shinzui/kikan/okf/use-cases/concepts/UC-43
  - mori://shinzui/kikan/okf/use-cases/concepts/UC-35
  - mori://shinzui/kikan/docs/cross-cutting-contracts
  - mori://shinzui/kikan/masterplans/7-deliver-inline-conversations-on-addressable-kikan-documents
---

# Hanmoto (版元) — Initial Specification

Hanmoto publishes HTML that agents and people author: architecture explainers, presentations,
briefings, and other pages that carry more than a chat message can. Its canonical identity is
`mori://shinzui/hanmoto`; this document is `mori://shinzui/hanmoto/docs/initial-spec`. The name
and the separate service boundary were accepted on 2026-11-24 in
`mori://shinzui/kikan/docs/hanmoto-publication-boundary`.

This is the initial service-owned specification. It defines required behavior and provisional
implementation shapes, not existing endpoints, event constructors, packages, or deployed services.
Names written in `code` below (commands, events, relations) are provisional until an owner plan
ratifies them. The source of truth for the service specification is this repository; Kikan retains
the portfolio boundary and the cross-service use cases.

## 1. Purpose and scope

Agents produce HTML constantly, and today it lands in repository folders such as
`docs/artifacts/` or `docs/presentations/`, or in a single-tenant static site. That gives a page
neither a stable identity outside its repository, nor a revision history readers can pin, nor
access control finer than "whoever can reach the site", nor a safe way to show it to someone
outside the organization. Hanmoto gives every such page those four properties.

A person or agent should be able to publish a page once, get back a link and a canonical
reference, publish again to create a new revision, and choose exactly which revision a given
reader sees. Readers inside the organization see what En allows them to see. A guest with no
account sees one publication, through a link that expires and can be revoked.

The initial release covers:

- Publications made of an entry HTML document plus assets (scripts, styles, images, fonts, data).
- Immutable, content-addressed revisions; a movable current pointer; labels.
- Storage in Google Cloud Storage, with a local adapter for development and tests.
- Serving from an isolated content origin under short-lived signed view grants.
- Roles decided through Shomei and En; revocable guest share links.
- Optional association with a Mori project, and Mori URIs for associated publications.
- A CLI and API that agents call directly.

Hanmoto supports standalone publishing, revision management, viewing and sharing. Shomei
provides identity and En provides authorization for this deployment. The Kikan deployment
adds the front door, member viewer and Meibo directory integration.

Later or separate work: Danwa discussion on publications (§10, designed for now, delivered later),
collaborative editing, a page builder or templates, server-side code execution, custom domains per
publication, passcode-protected or sign-in-required guest links, and full-text search across
publications.

## 2. Bounded context and ownership

Hanmoto's context is **Publication**. It owns what was published, in which revisions, and who may
see which revision.

| Owner | Authority |
|---|---|
| `mori://shinzui/hanmoto` | Publications, revisions, manifests, current pointer, labels, withdrawal, share links, view grants, revision bytes, content serving, publication events |
| `mori://shinzui/shomei` | Authentication of people and agents, sessions, machine and delegation tokens |
| `mori://shinzui/meibo` | Canonical principals, teams, and accountable agent ownership in the Kikan integration |
| `mori://shinzui/en` | Authorization decisions over the publication schema loaded by the deployment |
| `mori://shinzui/kikan-en` | Publication relationships and forwarded proofs in the Kikan deployment |
| `mori://shinzui/mori` | Projects, project identity and aliases, the Mori URI grammar and its resolution |
| `mori://shinzui/nagare` | Buckets, IAM and workload identity, content domains and TLS, signing-key custody and rotation, workloads |
| `mori://shinzui/danwa` | Conversations about a publication, when §10 is delivered |
| `mori://shinzui/kawa` | Published activity history |
| `mori://shinzui/kizashi` | Notifications such as "shared with you" |
| `mori://shinzui/kehai` | Live presence on a publication (optional) |
| `mori://shinzui/kansoku` | View analytics over permitted observations (optional) |

Hanmoto does not author, edit, or judge content. A publication says what someone published, not
that it is correct, approved, or a Decision; a briefing rendered from a Keiei Decision is not the
Decision. Hanmoto does not widen access to material embedded in a page: it cannot inspect what a
page reveals, so sharing is an explicit act by an authorized principal and is recorded (§7).

Nagare's static hosting remains the home for websites with build steps, custom domains, and
preview deployments. Hanmoto is not a site builder and does not run publication code on a server.

## 3. Domain model

**Publication.** Stable identity `pub_<typeid>`. Carries title, optional description, lifecycle
state, the accountable owner (an En subject), the current revision, labels, and an optional
Mori project association with a slug unique within that project. A publication with no current
revision is a draft and serves nothing.

**Revision.** Stable identity `rev_<typeid>` plus a per-publication sequence number starting at 1.
A revision is immutable. It carries its manifest digest, the author principal, the acting agent
session where an agent published, an optional message, optional source provenance (§8.3), the
publish time, and the canonical text extracted from its entry document (§10).

**Manifest.** The revision's content: the entry path (default `index.html`) and a list of files,
each with a relative path, SHA-256 digest, byte size, and media type. The manifest is serialized
canonically (UTF-8 JSON, keys sorted, files sorted by path), and its SHA-256 is the revision's
**content digest**. Two revisions with the same content digest have identical content.

Paths are relative, use `/`, are NFC-normalized, and are case-sensitive. A path containing `..`, an
empty segment, a leading `/`, a backslash, or a control character is rejected. Media types are
declared per file. The service sniffs content only to reject a declaration that contradicts it
(for example, an executable declared as `image/png`).

**Label.** A name that points to one revision, such as `presented-2026-11-20`. Labels can be moved;
every move is recorded.

**Share link.** Stable identity `share_<typeid>`. Scoped to one publication and either pinned to one
revision or following the current revision. It has an expiry, a creator, an optional note, and
an internal or external audience. It stores only the hash of its secret token (§7.3).

**View grant.** A short-lived signed token that lets one viewer load one revision from the content
origin (§6.2). View grants are minted on demand and never stored.

Lifecycle states: `active`; `archived` (only managers can view it, share links stop working, and it
can be restored); `erased` (bytes and descriptive metadata are deleted after the erasure is
recorded, a tombstone keeps identity and the erasure fact, and erasure cannot be undone).

## 4. Revisions and versioning

1. **Immutability.** Neither a revision's manifest nor its bytes ever change. A correction is a new
   revision.
2. **Publishing.** `PublishRevision` takes the manifest, an optional message and provenance, an
   operation key, and an optional `expectedCurrent` precondition. If the precondition fails, the
   command fails with the actual current revision, so two agents cannot overwrite each other
   unknowingly. By default publishing also moves current to the new revision. `setCurrent = false`
   publishes a revision without changing what current readers see.
3. **Idempotency.** Replaying a command with the same operation key returns the original result.
   Publishing a manifest whose content digest equals the current revision's returns the current
   revision and appends nothing, so an agent that reruns a publish creates no empty revisions.
4. **Current pointer.** `SetCurrentRevision` moves current to any non-withdrawn revision under an
   `expectedCurrent` precondition. Rollback is this command; history is never rewritten.
5. **Addressing.** Every revision stays addressable by publication plus sequence number, by revision
   ID, and by label. A reader following "current" sees the revision current when their view grant
   was minted. Grants are always bound to a concrete revision.
6. **Withdrawal.** `WithdrawRevision` removes a revision from serving, for example after an agent
   published a secret by mistake. The revision's manifest object is deleted at once, which makes the
   revision unresolvable by the gateway (§6.3). Bytes no other revision references are deleted.
   The event history records the withdrawal, the actor, and a reason; it does not keep the content.
   Current cannot point to a withdrawn revision; withdrawing the current revision requires naming
   its replacement or leaves the publication without a current revision.
7. **Retention.** Revisions are kept while the publication exists. Retention limits (for example
   "keep the last N unlabelled revisions") are a later, explicit policy; nothing is pruned silently.

## 5. Storage

Bytes live in one Nagare-provisioned GCS bucket per deployment, with uniform bucket-level access,
no public access, and object versioning off (content addressing makes it redundant):

```text
blobs/sha256/<hex>                 file bytes, written once, shared across revisions
manifests/<pub-id>/<rev-id>.json   canonical manifest of each non-withdrawn revision
staging/<upload-id>/...            unverified uploads, deleted by a bucket lifecycle rule
```

Upload is two-phase. `PrepareRevision` accepts the manifest and returns the digests the bucket does
not already hold, with an upload target for each: a streaming upload through the API, or a
short-lived GCS V4 signed upload URL for large files. Uploads land in `staging/`. `PublishRevision`
verifies every staged file's size and SHA-256 before promoting it into `blobs/`, writes the
manifest object, and only then appends `RevisionPublished`. A failure at any step leaves no event
and no visible revision. Unreferenced blobs are found and collected by a periodic sweep against the
event-sourced reference set, never deleted inline by a publish.

Storage sits behind a port with two adapters: GCS for deployments, and a local filesystem (or the
MinIO object store Nagare packages for local clusters) for development and tests. Domain logic
never depends on which adapter runs.

Provisional limits, configurable per deployment: 25 MB per file, 100 MB per revision, 2,000 files per
revision. A violation fails `PrepareRevision` and names the limit.

## 6. Serving and content security

Published HTML is untrusted active content: an agent may have written any script into it. Serving
is designed so that a page cannot reach a Kikan session, another publication, or Hanmoto's API
with the viewer's authority.

### 6.1 Origins

- **Content origin.** Revision bytes are served only from a dedicated content domain that is a
  separate registrable domain from the application and identity domains, with one subdomain per
  publication: `https://<pub-key>.<content-domain>/`. Application and Shomei cookies are never sent there.
  Each publication gets its own browser origin, so its storage, service workers, and scripts are
  separate from every other publication's.
- **Viewer shell.** Standalone readers use the Hanmoto viewer. Kikan members can use the Kikan
  viewer, and guests use Hanmoto's share host. The shell embeds
  the revision in an iframe sandboxed with `allow-scripts` and, by default, without
  `allow-same-origin`, `allow-top-navigation`, or `allow-forms`. The shell shows the title, the
  revision, whether it is current, and, later, discussion (§10). "Open full screen" navigates to the
  content origin directly; isolation does not depend on the frame.

### 6.2 View grants

A view grant is minted by the Hanmoto API after an authorization check. It binds the publication,
the concrete revision, the subject (a principal or a share link), the content origin it is valid
for, and an expiry. The default lifetime is ten minutes. It is signed with Hanmoto's grant key
(Ed25519). The gateway verifies it locally against the published key set.

The grant travels in the path, `https://<pub-key>.<content-domain>/~g/<grant>/<file-path>`, so the
page's relative links to its own assets carry it automatically. This needs no cookies and no
rewriting of authored HTML. Responses set `Referrer-Policy: no-referrer` so the grant does not leak
to third parties. An expired grant gets a page that asks the shell to mint a new one. Revocation
therefore takes effect within one grant lifetime, and that bound is stated wherever revocation is
shown to users.

### 6.3 Gateway

The content gateway is a separate workload from the API. It has read-only access to the bucket and
no database or En access. For each request it verifies the grant, resolves the revision's manifest
(cached for at most 30 seconds, so a withdrawal takes effect within that time), looks up the file,
and streams its blob with the declared media type. It never lists the bucket and never serves a
path the manifest does not declare.

Required response headers:

- `Content-Security-Policy` with `frame-ancestors` limited to the viewer shell origins,
  `form-action 'none'`, `base-uri 'self'`, and the deployment's network policy for
  `script-src`, `style-src`, `font-src`, `img-src` and `connect-src` (§12). The default allows the
  publication's own origin, inline code, `data:` and `blob:`, and nothing external.
- `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`,
  `Cross-Origin-Opener-Policy: same-origin`, `Cross-Origin-Resource-Policy: same-site`.
- `Permissions-Policy` denying camera, microphone, geolocation, payment, USB and similar features.
- `Cache-Control: private, immutable` for blobs (content-addressed bytes never change).

### 6.4 Signing and key custody

Two kinds of signing exist and both are Nagare-managed:

- **View-grant keys.** An Ed25519 key set held as a Nagare-managed secret with a rotation schedule.
  The API signs with the active key; the gateway accepts the active and the previous key during
  rotation.
- **GCS signed URLs.** Upload URLs, and optional download redirects for large files, are V4 signed
  URLs produced through the IAM `signBlob` permission of the workload's own service account. No
  exported service-account key exists. Nagare grants exactly that permission.

## 7. Authorization and sharing

### 7.1 Roles and permissions

Hanmoto uses a publication schema in its configured En deployment. The Kikan integration
adopts it in Kikan-En's relationship schema as requested in
`mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6`. The provisional shape is:

| Relation | Grants |
|---|---|
| `owner` | everything below, plus erasure and transferring ownership |
| `manager` | roles, current pointer, labels, archive/restore, withdrawal, share links |
| `editor` | publish revisions; view every revision |
| `commenter` | view; later, discuss (§10) |
| `viewer` | view the current revision and labelled revisions |
| `parent` | inherit roles from a containing object, such as a Mori project or Ren Space, once that object exists in the schema |

The permissions Hanmoto checks are `can_view`, `can_view_history`, `can_publish`, `can_manage`,
`can_share_internal`, `can_share_external`, and `can_erase`. Teams from Meibo can hold roles. Object
detail reads use `check`; listings use `lookup`, so a list never reveals publications the caller
cannot see, nor how many are hidden.

The management API accepts Shomei credentials directly from people and agents and asks its
configured En service for authorization. The Kikan GraphQL front door can forward Shomei
identity with a scoped En proof under `mori://shinzui/kikan/docs/architecture-atlas`. The Kikan
member viewer is tracked by `mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18`.
The gateway serves content only under view grants minted by Hanmoto after an En check (§6.2).

### 7.2 Agents as publishers

An agent authenticates with a Shomei machine or delegation token. In a standalone deployment,
the configured En provisioning policy determines the initial owner from authorized subjects.
In Kikan, the verified identity maps to a Meibo principal, the accountable owner recorded in
Meibo becomes `owner`, and the agent becomes `editor`. Each revision records the agent principal
and session that published it.
An agent may associate a publication with a Mori project only if it is authorized to publish into
that project.

### 7.3 Guest share links

- **Token.** 256 random bits, base64url-encoded, shown once at creation. Only its SHA-256 hash is
  stored.
- **Scope.** One publication, pinned to one revision (the default) or following current.
  Following current must be chosen explicitly. Publishing a new revision reports how many active
  external follow-current links will start showing it.
- **Expiry.** Required. The default and maximum lifetimes are deployment settings; the provisional
  values are 7 and 90 days.
- **Authority.** Creating an internal link requires `can_share_internal`; an external link requires
  `can_share_external`, which is not implied by `viewer`. Creation records the creator, the
  revision or follow-current choice, the audience, and the expiry.
- **Use.** A guest opens `https://<share-host>/s/<token>`. Hanmoto hashes the token and finds the
  link. It checks that the link is active and unexpired, the publication is active, and the
  revision is not withdrawn, and asks En whether `share_link:<id>` may view. It then mints a view
  grant whose subject is the share link and renders the guest shell. The shell has no listing, no
  history, and no other publications.
- **Revocation.** `RevokeShareLink` takes effect immediately for new visits and within one grant
  lifetime for open pages. Archiving, erasing, or withdrawing has the same effect on every link to
  the affected content.
- **Abuse limits.** Token lookups are rate-limited per client, and unknown and revoked tokens get
  the same response.

Guests have no identity and cannot comment. Sign-in-required invitations (a Shomei account with a
`viewer` grant) and passcode links are later work.

### 7.4 Privacy

Event payloads published beyond Hanmoto carry identities, titles, and revision facts, never content
bytes or extracted text. An erased publication's title and description are removed from read
models; the tombstone keeps only its identity, the erasure actor, and the time.

## 8. Mori integration (optional)

Hanmoto works without Mori: publishing, revisions, roles, and sharing never require Mori to be
available. Association adds project context and portable references.

### 8.1 Association

A publication may be associated with one Mori project identity, `mori://<ns>/<project>`, and a slug
unique within that project. Association and dissociation are recorded commands. Hanmoto normalizes
project aliases through Mori before storing an association, so it always stores the canonical
project identity. If Mori is unavailable, association fails clearly and publishing still succeeds.

### 8.2 URIs

Associated publications get Mori URIs through a new artifact kind, provisionally `publications`:

```text
mori://<ns>/<project>/publications/<slug>                   the publication (current revision)
mori://<ns>/<project>/publications/<slug>/revisions/<n>     one revision
```

Mori owns the grammar, resolution, and CLI output. Mori's table-driven reference grammar
(`mori://shinzui/mori/masterplans/21-support-mori-uris-for-extension-entities`) is the intended
mechanism; `mori://shinzui/mori/okf/improvement-requests/concepts/IR-74` requests the kind. Mori learns about associations
from Hanmoto's events or list API. Resolving a URI returns the Hanmoto reference and viewer URL; it
never grants viewing. Unassociated publications are referenced by their Hanmoto identity (§12).

### 8.3 Source provenance

A revision may record where its content came from: a repository's Mori identity, a path, and a
commit, or a plan's Mori URI. This lets a CLI republish a repository-committed HTML file, such as
`docs/artifacts/cross-team-initiatives-in-rei.html` in `mori://shinzui/kikan`, and lets a reader
trace a page back to its source. Provenance is metadata; Hanmoto does not fetch from repositories.

## 9. Nagare integration

Nagare supplies the infrastructure; it does not interpret publications. Hanmoto's deployment
declares, as typed Nagare managed resources:

- the publication bucket, with uniform access, no public access, and the `staging/` lifecycle rule;
- a workload identity for the API (read/write on the bucket and `signBlob` on itself) and a
  separate, read-only identity for the gateway;
- the content domain with wildcard DNS and a wildcard TLS certificate, plus the share host;
- the API, gateway, and sweep workloads, and the database the event store uses;
- the view-grant key set as a managed secret, with rotation.

`mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55` requests the missing Nagare capabilities: an application-declared bucket with
per-workload access and `signBlob`, a wildcard content domain on a separate registrable domain, and
a generated, rotating signing key set. Gaps are filed with Nagare rather than worked around in
Hanmoto.

## 10. Discussion on publications (designed now, delivered later)

Publications should become discussable through `mori://shinzui/danwa` under Kikan's
`kikan.inline-document-conversations` contract
(`mori://shinzui/kikan/masterplans/7-deliver-inline-conversations-on-addressable-kikan-documents`),
with Hanmoto as a document owner beside Rei notes and OKF concepts. The initial release prepares
for that without delivering it:

- Stable publication and revision identities, and a content digest per revision, which matches the
  content-digest revision model the contract is moving to.
- **Canonical text.** At publish time Hanmoto extracts the entry document's text: text nodes in
  document order, excluding `script`, `style`, `template` and hidden elements, with whitespace
  normalized. It stores the text with a mapping back to DOM positions, so Hanmoto can evaluate quote,
  prefix, and suffix selectors against any revision and report a passage as found, moved, or missing.
- **Selection bridge.** The content origin is cross-origin to the shell, so passage capture and
  highlighting need a small Hanmoto-served script inside the page. It talks to the shell over
  `postMessage`, and both sides check origins. Injecting it changes the served bytes, not the
  revision's content digest; this must be stated in the contract.

Commenting by guests requires an identity and is out of scope until sign-in invitations exist.

## 11. Events and integration

The provisional integration family is `hanmoto.v1`. Proposed domain events:
`PublicationCreated`, `PublicationRetitled`, `PublicationProjectAssociated`,
`PublicationProjectDissociated`, `RevisionPublished`, `CurrentRevisionChanged`, `RevisionLabelled`,
`RevisionWithdrawn`, `ShareLinkCreated`, `ShareLinkRevoked`, `PublicationArchived`,
`PublicationRestored`, and `PublicationErased`. They are publication facts, not awareness signals
or claims of existing constructors. Role changes are En relationship writes. Hanmoto records the
command that requested them for audit.

- `mori://shinzui/kawa` receives an authorized activity mapping for publishes, current changes,
  shares, and withdrawals.
- `mori://shinzui/kizashi` may notify a principal when something is shared with them or when a
  publication they follow gets a new current revision.
- `mori://shinzui/kehai` may show who is viewing a publication; Hanmoto does not depend on it.
- `mori://shinzui/kansoku` may receive bounded view summaries. Views are not domain events, and a
  view grant is not a page view.

## 12. Implementation shape and remaining decisions

The intended implementation is Haskell on the portfolio's event-sourced runtime
(`mori://shinzui/keiro` on `mori://shinzui/kiroku`). Candidate packages are a pure domain core, an
API contract library, persistence and migrations, a storage port with GCS and local adapters, the
API server, the content gateway, workers (blob sweep, event publication), a typed client, and a CLI.
None are declared as Mori packages yet. Runtime dependencies and versions are selected from current
releases during implementation.

The CLI is the agent interface. `hanmoto publish <path>` accepts a single HTML file or a directory.
Its options are `--publication`, `--project`, `--slug`, `--title`, `--message`,
`--expected-current`, and `--no-set-current`. It prints JSON with the publication, revision, sequence
number, content digest, viewer URL, and Mori URI when there is one. `hanmoto share`,
`hanmoto revisions`, and `hanmoto current set` cover the rest. An agent skill wraps these commands.

Decisions implementation must settle:

- **Runtime reference scheme.** Whether unassociated publications get a C1 reference scheme (for
  example `hanmoto://publication/pub_…`) or are always referenced through Mori. A new scheme is a
  change to Kikan's shared contracts and needs Kikan's approval. Until then, no unregistered scheme
  is introduced; use the opaque TypeIDs.
- **Network policy.** Whether pages may load from an allowlist of external origins (font and
  chart-library CDNs are common in agent output), or must be self-contained, with the CLI inlining or
  vendoring external assets. Self-contained is safer for guests' privacy and for durability.
- **Sandbox flags.** Whether `allow-same-origin` is granted inside the per-publication origin, so
  pages can use local storage, and whether `allow-popups` is allowed.
- **Public Suffix List.** Whether to list the content domain on the PSL so per-publication
  subdomains are separate sites, not only separate origins.
- **Parent objects.** Which container objects (Mori project, Ren Space, workspace) publications
  inherit roles from, and who owns those objects in `mori://shinzui/kikan-en`.
- **Limits and lifetimes.** Final file and revision size limits, grant lifetime, share-link default
  and maximum expiry, and the manifest cache lifetime.
- **Encodings.** Event wire encodings, the Activity Envelope mapping, API schemas, and relation names.

## 13. Acceptance matrix

| Scenario | Observable proof |
|---|---|
| Publish | A single file and a directory both publish; the CLI returns identity, revision, digest, and URL; limits fail with the named limit |
| Revisions | A second publish creates revision 2; revision 1 stays addressable; an identical republish appends nothing; a stale `expectedCurrent` fails with the actual current |
| Rollback | Moving current to revision 1 changes what current readers see and records the move; history is unchanged |
| Atomicity | A failed upload or digest mismatch leaves no event, no manifest, and no visible revision |
| Isolation | A page's script cannot read Kikan or Shomei cookies, another publication's storage, or call Hanmoto's API as the viewer; the security headers are present on every response |
| Authorization | A viewer without `can_view` gets a denial that does not reveal the title; listings omit unauthorized publications without hidden counts |
| Standalone | A person and agent publish and view through Hanmoto with Shomei and En. Hanmoto serves its own viewer and guest link flows with the Kikan components absent |
| Agent publish | An agent publishes with a machine token; the accountable owner becomes owner; revisions record the agent and session |
| Guest link | A pinned link shows only its revision; it expires; revocation stops new visits immediately and open pages within one grant lifetime; unknown and revoked tokens look the same |
| Withdrawal | A withdrawn revision stops serving within the manifest cache lifetime; bytes no other revision references are deleted; links to it stop working |
| Mori | An associated publication resolves through its Mori URI to the same publication and revision; Mori downtime does not block publishing |
| Failure honesty | Storage, En, or Mori unavailability yields explicit errors, never a blank page presented as content or a silently public fallback |
| UC-42, UC-43 | Real-service evidence across Hanmoto, Shomei, En, and Nagare, including the negative cases in each use case |

Unit and property checks cover manifest canonicalization, path validation, and the revision rules.
Integration checks use real persistence and a real bucket or the local storage adapter. Browser
tests prove isolation, which a unit test cannot.
