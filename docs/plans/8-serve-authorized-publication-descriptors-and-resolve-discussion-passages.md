---
id: 8
slug: serve-authorized-publication-descriptors-and-resolve-discussion-passages
title: "Serve authorized publication descriptors and resolve discussion passages"
kind: exec-plan
created_at: 2026-11-25T14:17:07Z
intention: "intention_01m89gf4evevv8g0yh7mbsxhg4"
provenance:
  created_by:
    model: "gpt-6.2-sol"
    harness: "codex-cli"
    at: 2026-11-25T14:17:07Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T18:12:15Z
      mode: "implement"
      note: "Implement the authorized source and passage operations and verify the fixture browser handoff."
---

# Serve authorized publication descriptors and resolve discussion passages

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A member can select a passage on an immutable Hanmoto revision and start a Danwa thread.
Hanmoto verifies the candidate against the stored entry text and gives Danwa the original
revision and quote. Returning through a pinned link recovers the same permitted revision, even
after the current pointer advances.

Kikan's composition plan is
`mori://shinzui/kikan/plans/52-prove-inline-discussions-on-project-associated-hanmoto-publications`.
It defines the publication extension of contract v2. The contract package appears under
`mori://shinzui/kikan`, project-relative
`docs/architecture/evolution/conformance/inline-document-conversations/` (artifact URI pending).

## Progress

- [x] 2026-11-25. Verified the Hanmoto descriptor and canonical entry text through typed HTTP
  requests backed by real PostgreSQL and an association fixture. Covered current, retained,
  digest mismatch, unknown association, revoked authority, resolver outage and withdrawal.
- [x] 2026-11-25. Verified revision-bound capture and resolution through Hanmoto's HTTP routes.
  Chromium captured the same scalar candidate in an opaque frame, then the fixture shell
  discarded a delayed message on the replaced frame's port. The selector request count stayed at one.
- [ ] Connect the production association lookup and record the composed publication gate
  with the Kikan member viewer, Mori references, and Danwa attachment operations.

## Surprises & Discoveries

`hanmoto-api/src/Hanmoto/Api/Publication.hs` serves revision metadata and per-revision view grants.
The stored text map is private. Existing quote matching can distinguish found, moved and missing;
shared discussion resolution also needs to distinguish multiple plausible matches and preserve
the original snapshot.

The gateway needs an explicit UTF-8 response charset for authored entry pages to give
Chromium and the stored map the same text even when an entry lacks a meta charset.
The Kikan publication gate returned `not_run` with no configured service bindings. Plan 6
still owns the association projection, and the Kikan member viewer is pending.
[FRIC-11](../friction-log/11-the-publication-gate-has-no-composed-runtime-binding.md)

## Decision Log

Keep the canonical text map and revision authority in Hanmoto. The Kikan shell binds the
capture channel to the active opaque frame, and Danwa owns the authoritative thread. Use the
authored manifest digest which is computed before bridge injection.

2026-11-25. Bind the association through `Management.publicationAssociation`, a trusted
lookup by typed publication ID. The lookup returns one normalized unpinned Mori reference,
missing, or unavailable. The Hanmoto adapter compares it against the caller's normalized
reference. Standalone answers `reference_unavailable` until Plan 6 supplies the projection.
All three source reads require fresh publication view authority and follow the existing history
policy for pinned revisions. Kikan and Danwa own discussion and thread authorization.

## Outcomes & Retrospective

The six Hanmoto suites passed, including the Chromium gateway fixture. The standalone share
test opened a valid guest link through real Shomei, En, PostgreSQL, Hanmoto and Chromium.
The API rejected the guest without member credentials and rejected the signed content grant
when supplied as a bearer token. The Kikan contract v2 fixture package at checkout `2694f4a`
passed 35 scenarios, 214 steps and 29 unit tests, including IDC-33 through IDC-35. The
publication runner exited 2 before adapter execution. It supplied no deployed service revisions
or browser evidence. FRIC-11 was accepted because
`mori://shinzui/kikan/plans/52-prove-inline-discussions-on-project-associated-hanmoto-publications`
tracks the missing runtime proof.

## Context and Orientation

Read [the publication specification](../initial-spec.md) §8 and §10, [Plan 3](3-publish-verified-revisions-with-local-storage-and-unkai.md),
[Plan 5](5-serve-isolated-revisions-and-revocable-guest-links.md),
[Plan 6](6-associate-mori-projects-and-deliver-publication-events.md),
and [the grant isolation decision](../adr/006-bind-view-grants-to-isolated-origins.md).
`hanmoto-core/src/Hanmoto/Publication/Manifest.hs` owns canonical manifest encoding.
`hanmoto-core/storage/Hanmoto/Publication/Storage/Publish.hs` persists the map at publish time.
`hanmoto-core/storage/Hanmoto/Publication/Storage/TextMap.hs` excludes hidden subtrees
and records scalar offsets plus browser DOM UTF-16 positions. The inherited gateway keeps
view grants and authored content isolated from application credentials.

## Plan of Work

### Milestone 1 — Describe one authorized publication revision

Use the existing management authentication and per-revision view check, with typed handler and
OpenAPI declarations. Validate the association and requested revision from the trusted caller.
Current and pinned links use the same canonical Mori publication identity, with the pinned
revision number and manifest digest separate. Return the descriptor only after authorizing
access. Distinguish a retained pinned revision from a withdrawn revision, an unexpected digest,
and a missing association. A withdrawn pin cannot read the replacement current revision.
Return no title or revision metadata for denied/unknown callers. Serve the same stored canonical
text that selectors use through the authorized operation, never via an unscoped text-map URL.
The viewer deep link carries no view grant. Verify against IDC-33 and IDC-35.

### Milestone 2 — Validate and resolve a revision-bound passage

Accept the captured scalar offsets and exact/prefix/suffix candidate with explicit revision
number and digest scoped to the authorized publication. Validate offsets and quote against the
stored map. Reject a mismatch, including browser UTF-16 offsets used as scalar coordinates.
Extend quote search to return multiple sorted candidates and no selected location when
relocation is ambiguous. Preserve the original quote when content moves or disappears.
Exercise stored entry text with hidden subtrees, repeated quotes and non-BMP characters.

The shell in `mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18` validates the active
frame and port before triggering the authenticated selector read. Move to a second revision
and verify a replaced frame's message is ignored. An operator can exercise the Hanmoto handler
first with a fixture shell, then record a real Kikan browser run for IDC-34. A guest share grants
only its view operation and cannot use the member selector/discussion API.

## Concrete Steps

From Hanmoto's repository root, use the existing development environment and disposable
database fixtures.

```bash
cabal test hanmoto-core-manifest hanmoto-core-storage hanmoto-server-management hanmoto-server-gateway
cabal test hanmoto-core-publish-recovery hanmoto-api-openapi
just browser-isolation-test
just openapi-check
git diff --check
```

Run `just share-test` with the provider binary paths in `SHOMEI_SERVER`, `SHOMEI_ADMIN`,
`EN_SERVER`, and `EN_MIGRATE`. Set `HANMOTO_PLAYWRIGHT_MODULE` to the installed Playwright
`index.mjs` to include Chromium. The suite uses disposable services and does not require an
existing database.

From the root of `mori://shinzui/kikan`, run the fixture package and later its separate
publication gate for real Mori references, the member shell and Danwa interactions.
Record service revisions for the operations the gate exercised and list any pending groups.

```bash
cd docs/architecture/evolution/conformance/inline-document-conversations
bash run-all.sh
python3 -m unittest test_verify
bash run-real.sh --gate publication --config /path/to/test-config.json --output /path/to/new-run-directory
```

## Validation and Acceptance

Show current and old pinned descriptors with the expected digest, data suppression on revoked
access, and the explicit withdrawn result after current advances. Show a validated selection
and its live original/moved/ambiguous/orphaned dispositions with a stable attachment snapshot.
The composed gate also checks that a stale frame, denied member and unauthenticated guest
cannot use member discussion operations.

## Idempotence and Recovery

Use isolated publication and principal records. Descriptor and selector requests are
read-only. On grant expiry, reauthorize the same pinned revision and classify any denial or
withdrawal. Publishing again or refreshing the frame cannot rewrite an original attachment.

## Interfaces and Dependencies

Mori owns project association normalization and pinned reference resolution under
`mori://shinzui/mori/okf/improvement-requests/concepts/IR-74`. Local descriptor work can begin
with the existing publication identity, revision store and authority. The member shell requires
`mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18` and scoped publication authority under
`mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6`. Danwa attachment and
rediscovery come from `mori://shinzui/danwa/okf/improvement-requests/concepts/IR-3`.

The routes are under `/v1/publications/{publication}/discussion-source` in
`hanmoto-api/src/Hanmoto/Api/Publication.hs`. Each takes a required `canonicalRef` query
parameter with Mori's normalized, unpinned reference. Kikan supplies this after alias
resolution and retains the submitted link and alias fields when it normalizes the descriptor
into contract v2. Omit `revisionNumber` on GET to select current. Supply a positive number
to pin a revision and send `manifestDigest` with its `sha256:` prefix to assert an expected
digest. The response's `revisionId` can be used with the existing view-grant operation.

POST `validate-passage` with `revision` (number and token) and `selector` (canonical text
version, half-open scalar position, and exact quote with optional prefix and suffix).
The shell takes the number and token from the descriptor of the frame it bound to the
port. It maps the bridge's `start` and `end` into `position` and its `quote` string into
`quote.exact`. The validated response preserves the selector, revision and snapshot for
Danwa. POST that saved record to `resolve-passage` to compare it against the authorized
current revision. The result includes the checked revision and original snapshot. Ambiguous
results have sorted candidates and omit position. Orphaned results omit both.
