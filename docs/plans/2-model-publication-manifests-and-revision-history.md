---
id: 2
slug: model-publication-manifests-and-revision-history
title: "Model publication manifests and revision history"
kind: exec-plan
created_at: 2026-11-24T19:07:19Z
intention: "intention_01m87f6xr0eeh8rhc8eehe3tzd"
master_plan: "docs/masterplans/1-bootstrap-the-hanmoto-publication-service.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-24T19:07:19Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T04:16:44Z
      mode: "implement"
      note: "Implement the publication manifest and identity contract and advance the revision lifecycle"
---

# Model publication manifests and revision history

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Publishing gives a page a stable identity, immutable history and a movable current revision. This child supplies the canonical bytes, domain decisions and PostgreSQL replay proof used by the publisher and gateway. See §§3–5 and 10–11 of the [initial specification](../initial-spec.md).

## Progress

- [x] 2026-11-25. M1. The shared manifest codec reproduced the checked-in bundle's canonical bytes and SHA-256 `85bc9999524b073b9b17c758871c82c66e9c73e0368d436279ceeac3f5c94962`. Six tests cover the fixture bytes, normalized paths, case sensitivity, malformed metadata, limits and TypeID prefixes. The bundle is available for the downstream CLI, storage and gateway checks.
- [x] 2026-11-25. M2. PostgreSQL tests passed across independent writers and closed and reopened store pools. They cover receipt replay, a pinned publish, identical-content no-op, stale current, rollback, revision addressing, withdrawal, archive and restoration, erasure, and rebuilding removed projection rows. The generated conformance suite passed with behavior-complete enabled. Two re-scaffolds followed by formatting preserved the source bytes.

## Surprises & Discoveries

The retained Nix scope needed the published Hackage revision 10 of the unicode-transforms 0.4.0.1 package metadata to accept the retained Unicode tables and QuickCheck versions. Cabal's pinned index-state already includes revision 10. See FRIC-3 in docs/friction-log/.

## Decision Log

- 2026-11-25. Use one canonical JSON codec for manifest writes and storage reads, with the exact wire rules in [the canonical manifest ADR](../adr/002-canonical-manifest-bytes.md). Enforce configured upload limits at preparation. Historical manifests are decoded with the same structural contract after a limit changes.
- 2026-11-25. Let the workspace context supply the Haskell root so that the generator writes `Hanmoto.Publication.Generated` beside the hand-owned modules. The explicit seed prefix duplicated the context in generated paths.
- 2026-11-25. Use the Keiro controlled append callback to commit publication facts, projections, reference rows, erasable metadata and receipts together. Verify the observed publication version inside the transaction. See [the revision durability ADR](../adr/003-commit-revision-facts-and-receipts-together.md).

## Outcomes & Retrospective

Publication mutations and reads are available through `Hanmoto.Publication.Store`. The storage plan can now submit a verified manifest and query its committed revision. `just test`, `just keiro-conformance`, `just keiro-diff` and `just openapi-check` passed. FRIC-3 was accepted once the official Hackage metadata revision built in the retained scope.

## Context and Orientation

Start from the seed and migrated fixture of [docs/plans/1-seed-the-keiro-service-and-migrate-postgresql.md](1-seed-the-keiro-service-and-migrate-postgresql.md). The checked DSL workspace is domain/hanmoto.keiro-workspace. A publication aggregate is the consistency boundary that serializes decisions about one publication. An operation key identifies a caller’s retry, a revision ID identifies immutable content in history, and a content digest identifies canonical manifest bytes. These serve different purposes. Follow mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-2 and mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-4 for generated contracts, hand-owned decisions and concept modules. No local ADR existed at creation.

## Plan of Work

M1. In hanmoto-core/src/Hanmoto/Publication define TypeID-backed publication, revision and share identities and validated path, digest, size, media type, sequence, entry path and manifest types. Use one UTF-8 canonical JSON encoder with specified key order, files sorted by normalized path, fixed numeric and escaping rules. Require the HTML entry to exist, default to index.html, reject duplicates after NFC normalization, forbidden path components and control characters. Validate configured file count, individual and aggregate sizes before accepting staging. Keep byte sniffing in the storage implementation. Declare the core manifest interface and commit fixtures including exact canonical bytes and SHA-256. Test reordered inputs, Unicode equivalents and distinct case-sensitive paths.

M2. Add complete Publication members to the workspace, scaffold into hanmoto-core and implement hand-owned decisions next to the generated modules. Retitle, create draft, publish, change current, label/move, withdraw with reason/replacement, archive/restore and erase. Preserve creator, author, agent session, message, provenance and event time. Current may be absent. Compare expectedCurrent before a new command, return actual current on conflict, honor setCurrent=false and suppress an identical-to-current publish. Persist operation result/identity with the commit so a retry returns its original response after current changes. Bind keys to command intent and scope. Store one ordered revision sequence per publication and serialize concurrent writes by stream version. Enforce label and replacement targets belong to the same publication and are eligible.

Build current/history/labels/lifecycle and blob reference projections in the hanmoto schema with migrations and rebuild checks. Model the committed references from digest metadata without retaining authored text or bytes in immutable public events. Keep text/DOM maps and descriptive fields that must be erased in removable storage and ensure rebuilding after erasure produces only the tombstone. Extend public commands and projections in their owning verticals when share and association behavior is introduced. Publish an internal typed commit seam for a verified manifest, its recovery operation and reference changes. Only storage coordination may submit it in the running service.

## Concrete Steps

In the repository root, enter the seed shell. Install the matching released keiro-dsl at the path used by the generated recipes. Include the emitted conformance package in cabal.project when the first aggregate exists.

```bash
nix develop
just keiro-check
just keiro-scaffold
just build
just keiro-conformance
just keiro-diff
cabal test hanmoto-core
just test
```

## Validation and Acceptance

M1 acceptance uses the [checked-in bundle](../../hanmoto-core/test/fixtures/manifest-bundle/) and `cabal test hanmoto-core:hanmoto-core-manifest`. The CLI and gateway use this fixture when their implementations are available. For M2 run a command-level integration test on a fresh database, replay the same key after a later publish, roll back to revision one, withdraw the current revision and rebuild projections. Two writers with the same expectedCurrent and distinct changes yield exactly one winner. Confirm a no-op adds no event, previously published revisions remain addressable by id, sequence and label, and rebuild of an erased publication restores only identity, actor and time. Re-scaffolding and running the DSL diff against a committed baseline must preserve the hand-owned behavior. Follow mori://shinzui/keiro-runtime-patterns/docs/architecture-spec-and-scaffolding.

## Idempotence and Recovery

Append versioned events and forward migrations. Retry a conflicted command with its original operation key to discover a committed result before deciding whether a new command is appropriate. Rebuild disposable projections from the event log, retaining the old projection until comparisons pass.

## Interfaces and Dependencies

Hard prerequisite is [docs/plans/1-seed-the-keiro-service-and-migrate-postgresql.md](1-seed-the-keiro-service-and-migrate-postgresql.md) complete. Hanmoto.Publication owns manifest, revision, lifecycle, expected-current and private event types. The acceptance fixture is the handoff to local/GCS storage. The committed reference and consistent history reads are the handoff to workers, authorization and the CLI. Dependency sources are mori://shinzui/keiro and mori://shinzui/kiroku.
