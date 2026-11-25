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

- [ ] Serve an authorized descriptor and canonical entry text for the exact permitted revision.
- [ ] Validate and resolve revision-bound selectors and prove browser capture isolation with the Kikan shell.

## Surprises & Discoveries

`hanmoto-api/src/Hanmoto/Api/Publication.hs` serves revision metadata and per-revision view grants.
The stored text map is private. Existing quote matching can distinguish found, moved and missing;
shared discussion resolution also needs to distinguish multiple plausible matches and preserve
the original snapshot.

## Decision Log

Keep the canonical text map and revision authority in Hanmoto. The Kikan shell binds the
capture channel to the active opaque frame, and Danwa owns the authoritative thread. Use the
authored manifest digest which is computed before bridge injection.

## Outcomes & Retrospective

Runtime proof pending. Review source and frame authorization together when accepting this plan.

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
cabal test hanmoto-api-openapi
git diff --check
```

Run Kikan's fixture package and later its separate publication gate for real Mori references,
the member shell and Danwa interactions. Record actual service revisions; leave unavailable
operation groups pending.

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
Kikan IR-18 and scoped publication authority under
`mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6`. Danwa attachment and
rediscovery come from `mori://shinzui/danwa/okf/improvement-requests/concepts/IR-3`.
