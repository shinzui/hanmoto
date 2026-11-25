---
id: 3
slug: publish-verified-revisions-with-local-storage-and-unkai
title: "Publish verified revisions with local storage and Unkai"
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
      at: 2026-11-24T23:48:58Z
      mode: "update"
      note: "Use the published Unkai 0.1.0.1 packages as the M3 dependency baseline"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T04:45:11Z
      mode: "implement"
      note: "Implement generation-bound storage and wire publication recovery"
---

# Publish verified revisions with local storage and Unkai

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

An authorized caller can stage a bundle, verify its bytes and publish once. A reader gets only a committed revision. Hanmoto uses the same storage contract on a local filesystem and on GCS through Unkai. This implements §§3–5 and 10 of the [initial specification](../initial-spec.md).

## Progress

- [x] 2026-11-25. M1. Four filesystem tests exercised staged streaming, verification and deduplication, canonical manifests, generation conflicts, bounded reads and writes, and concurrent create-if-absent. The adapter exposes separate reader and writer records within the core storage sublibrary.
- [x] 2026-11-25. M2. PostgreSQL and filesystem tests injected interruptions after manifest creation and after commit, then retried the same operation. They verified invalid upload rejection, text selection, no-op receipt replay, durable withdrawal cleanup, concurrent publication of shared bytes and reclamation after the last reference was erased.
- [x] M3. The Unkai adapter passes object-operation and V4 upload-signing contract tests and builds from a reproducible dependency selection.

## Surprises & Discoveries

On 2026-11-24, version `0.1.0.1` of the runtime, core and GCS bindings became available on Hackage. The upstream repository has a matching `v0.1.0.1` tag. The release includes streaming upload and download and generated GCS object requests. [unkai on Hackage](https://hackage.haskell.org/package/unkai-0.1.0.1), [unkai-core on Hackage](https://hackage.haskell.org/package/unkai-core-0.1.0.1), [unkai-storage on Hackage](https://hackage.haskell.org/package/unkai-storage-0.1.0.1)

The retained versions of five dependencies fell outside the released SDK bounds. Cabal and Nix now use the same retained versions with scoped SDK bounds. See [FRIC-4](../friction-log/4-unkai-release-bounds-exclude-the-retained-runtime-dependencies.md).

## Decision Log

- 2026-11-24. Use the Hackage release as the M3 dependency baseline now that all three libraries are available at the same version.
- 2026-11-25. Use the SDK's ADC token store and HTTP manager for IAM Credentials signing. The signing request binds the exact staging object, content length, expiry and generation-zero condition. See [ADR 004](../adr/004-bind-object-operations-to-generations.md).
- 2026-11-25. Store each local generation and payload in one immutable inode. Publish by atomic hard link and serialize generation-checked deletes and source copies with a stable per-object lock. See [the storage ADR](../adr/004-bind-object-operations-to-generations.md).
- 2026-11-25. Reserve a proposed revision ID in PostgreSQL before staging. Hold publication and ordered blob advisory locks through verification, object publication and the event transaction. The event transaction commits the receipt, text map and completion state together. Failed withdrawal deletion leaves a durable queue record with the exact manifest generation.

## Outcomes & Retrospective

M3 passed through `nix develop -c just test`. The local HTTP fixture checked SDK authentication, bounded multipart creation, generation-bound media, rewrite continuation, deletion and paginated inventory. A separate fixture checked the independently calculated V4 string-to-sign, IAM request and resulting PUT headers. EP-7 owns the live bucket and workload-identity proof.

## Context and Orientation

Start after [docs/plans/2-model-publication-manifests-and-revision-history.md](2-model-publication-manifests-and-revision-history.md) M1 delivers its canonical manifest and golden bytes. The database commit seam comes with that child’s M2. Place concept-owned port and adapters in a dedicated internal library component available to server and workers within the six-package tree. Keep the restricted reader available to the gateway without linking a running database client or acquiring a writer identity. See mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-4. No local ADR existed at creation.

## Plan of Work

M1. Define a read-only port for manifest lookup and blob streaming plus a writer for missing-digest lookup, staged upload, generation-bound verify/promote, conditional manifest create/delete and sweep inventory. Use blobs/sha256/<hex>, manifests/<pub-id>/<rev-id>.json and staging/<upload-id>/. Separate user paths from storage keys. Use a temporary directory, bounded reads and atomic create-if-absent operations for the filesystem adapter. Reuse the canonical manifest to resolve files. Bind staged objects to an upload attempt and the exact generation read during verification. Missing uploads, contradictory media declarations, digest and size errors must name the failure.

M2. With the domain child complete, implement PrepareRevision and PublishRevision orchestration. Verify the declared and actual byte limits and media types, promote validated bytes immutably, then persist the canonical manifest before appending the domain event. Extract normalized text from the entry HTML in document order, skipping script, style, template and hidden subtrees. Associate offsets with DOM positions on that revision and test quote/prefix/suffix selection. Store that material privately, separately from authored digests. Use a durable attempt record keyed by operation, unique revision allocation, conditional writes and retry reconciliation. A request that loses expectedCurrent or fails verification leaves no manifest or visible revision. A crash between stores may leave an uncommitted object. Fence readers/grant minting to committed data, reconcile abandoned attempts and remove only their matching manifest generation. A timeout after a successful DB commit must return the original result on retry.

Implement immediate manifest invalidation/removal on withdrawal and erasure with durable retry on storage failure. Queue cleanup of unshared bytes and private text. A periodic worker computes candidates from the event-derived reference set, protects in-flight promotions and rechecks reference/lease state under a per-digest serialization rule before deletion. A grace period alone cannot protect a concurrent reference. Test restart and shared blobs.

M3. Start with Hackage version `0.1.0.1` of mori://shinzui/unkai/packages/unkai, mori://shinzui/unkai/packages/unkai-storage and mori://shinzui/unkai/packages/unkai-core. Check the published Cabal metadata and tagged source before setting dependency bounds. Use a Cabal index-state that includes the selected releases and verify that Cabal and Nix resolve the same versions. Inspect credential discovery, streaming media, conditional insert/rewrite/get/delete and IAM support. Exercise a streaming write/read/conditional promotion first. Test pagination or rewrite continuation wherever the selected operation needs it. Implement keyless, short-lived V4 PUTs scoped to one staging key with the workload identity’s IAM signBlob. For missing generic capabilities add a focused Unkai test and upstream change, then consume the tested revision. Keep bucket naming, lifecycle, expiry policy and error mapping in Hanmoto.

## Concrete Steps

From the root, confirm the release in Hackage and upstream tags, then run the proposed storage acceptance targets in the development shell. Implement these recipes as part of this child.

```bash
mori registry show shinzui/unkai --full
git ls-remote --tags https://github.com/shinzui/unkai.git
for package in unkai unkai-core unkai-storage; do
  curl -fsSL "https://hackage.haskell.org/package/$package-0.1.0.1/$package.cabal"
done
nix develop
just storage-local-test
just publish-recovery-test
just storage-unkai-test
```

## Validation and Acceptance

Run identical object-behavior cases against the filesystem and an isolated GCS endpoint/HTTP fixture through the actual Unkai client. Assert streamed bytes, missing vs unavailable, create conflicts, stale generations and resumable cleanup. Check signed request canonicalization against a known V4 fixture and inspect the signBlob request using a test signer. A live GCS PUT using actual workload identity is the deployment gate. Inject failure before and after manifest creation, commit, cleanup and sweep. Repeat with concurrent publishes of the same blob and verify surviving references still stream. Confirm an identical retry causes no extra event, and changed/withdrawn content has the specified object visibility. Treat read failures as errors.

## Idempotence and Recovery

Give every test a fresh object prefix or filesystem root and disposable migrated database. Persist operation outcomes and retry only generation-matched cleanup. Never recursively clean a shared bucket. An unavailable signer can fail preparation of a signed target explicitly while the independently tested API streaming path remains available.

## Interfaces and Dependencies

Hard prerequisite to start is [docs/plans/2-model-publication-manifests-and-revision-history.md](2-model-publication-manifests-and-revision-history.md) M1. M2 additionally requires [docs/plans/2-model-publication-manifests-and-revision-history.md](2-model-publication-manifests-and-revision-history.md) complete. M2 exposes the verified publish command, private text map and restricted reader used by the HTTP API and gateway. M3 owns Unkai dependency selection and adapter behavior. GCS access and signing with the actual deployed identity are verified in [docs/plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md](7-deploy-hanmoto-and-prove-the-publication-use-cases.md).
