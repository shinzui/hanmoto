---
id: 1
slug: bootstrap-the-hanmoto-publication-service
title: "Bootstrap the Hanmoto publication service"
kind: master-plan
created_at: 2026-11-24T19:07:09Z
intention: "intention_01m87f6xr0eeh8rhc8eehe3tzd"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-24T19:07:09Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-24T23:48:58Z
      mode: "update"
      note: "Record the Unkai Hackage release and the remaining adapter and deployment checks"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T03:59:28Z
      mode: "implement"
      note: "Begin implementation and reconcile the registry with verified milestones"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T13:09:40Z
      mode: "update"
      note: "Define standalone acceptance with Shomei and En and scope Kikan dependencies to its integration."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T13:56:13Z
      mode: "implement"
      note: "Record the standalone En and viewer checkpoints and the Shomei session-kind gate"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T15:28:52Z
      mode: "implement"
      note: "Record real standalone management acceptance and resume guest sharing"
    - model: "claude-fable-5-2"
      harness: "claude-code"
      at: 2026-11-26T14:49:48Z
      mode: "implement"
      note: "Record the Nagare IR-55 delivery and the remaining live deployment gate"
    - model: "claude-opus-5-5"
      harness: "claude-code"
      at: 2026-11-28T20:43:24Z
      mode: "implement"
      note: "Start EP-6 on the standalone EP-4 binding and record the M1 association checkpoint"
    - model: "claude-opus-5-5"
      harness: "claude-code"
      at: 2026-12-13T06:56:39Z
      mode: "update"
      note: "Record Mori's delivery of IR-74 and name IR-75 as the remaining Labs binding gate"
---

# Bootstrap the Hanmoto publication service

This MasterPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.


## Vision & Scope

Hanmoto lets a person or agent publish an HTML file or directory, share a stable viewer URL, pin or roll back a revision, and give a guest revocable access to one page. An authorized reader loads the authored HTML on an isolated origin. The service owns publication history and storage. Shomei, Meibo and En supply identity and authority, Mori supplies optional project resolution, and Nagare provisions the deployment. The [initial specification](../initial-spec.md) is the release contract. The first runnable checkpoint is a local service with migrated PostgreSQL. Standalone acceptance proves real publishing, viewing and sharing with Shomei and En. The Kikan integration adds its front door, member viewer, Meibo directory and portfolio use cases.

The bootstrap includes the text map and selection protocol that future discussion needs. Commenting, a site builder, collaborative editing, custom domains per publication, sign-in invitations, retention policy and search remain future work. Optional presence and analytics are outside this release.

## Decomposition Strategy

Use the existing Seihou Keiro seed. Its six-package layout separates the public HTTP contract, server, client, domain, workers and migrations. Plan by observable behavior across those packages. A pure manifest fixture can be accepted before the database-backed revision lifecycle, and a local publish can exercise the management API before the GCS adapter is ready. Keep guest access and content serving together so that revocation is tested through the browser. Keep optional project resolution and downstream delivery off the standalone publish path.

Hanmoto has no local ADR or registered ADR bundle at creation. The relevant portfolio decisions are separate store/framework/application schemas (mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-1), checked DSL contracts (mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-2), transport selection by failure semantics (mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3), six packages with generated and hand-owned concept modules (mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-4), and Settei configuration (mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-5). The accompanying implementation references are mori://shinzui/keiro-runtime-patterns/docs/architecture-spec-and-scaffolding, mori://shinzui/haskell-jitsurei/docs/core-standards and mori://shinzui/haskell-jitsurei/docs/api-servant-routes.

## Exec-Plan Registry

| # | Title | Path | Hard Deps | Soft Deps | Status |
|---|---|---|---|---|---|
| 1 | Seed the Keiro service and migrate PostgreSQL | [docs/plans/1-seed-the-keiro-service-and-migrate-postgresql.md](../plans/1-seed-the-keiro-service-and-migrate-postgresql.md) | None | None | Complete |
| 2 | Model publication manifests and revision history | [docs/plans/2-model-publication-manifests-and-revision-history.md](../plans/2-model-publication-manifests-and-revision-history.md) | EP-1 | None | Complete |
| 3 | Publish verified revisions with local storage and Unkai | [docs/plans/3-publish-verified-revisions-with-local-storage-and-unkai.md](../plans/3-publish-verified-revisions-with-local-storage-and-unkai.md) | EP-2 M1 to start. EP-2 complete for M2 | None | Complete |
| 4 | Authorize management commands and ship the publishing CLI | [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](../plans/4-authorize-management-commands-and-ship-the-publishing-cli.md) | EP-3 M2 | None | In Progress |
| 5 | Serve isolated revisions and revocable guest links | [docs/plans/5-serve-isolated-revisions-and-revocable-guest-links.md](../plans/5-serve-isolated-revisions-and-revocable-guest-links.md) | EP-4 M1 to start. EP-4 standalone management binding for M2 | None | Complete |
| 6 | Associate Mori projects and deliver publication events | [docs/plans/6-associate-mori-projects-and-deliver-publication-events.md](../plans/6-associate-mori-projects-and-deliver-publication-events.md) | EP-4 standalone management binding to start. EP-5 M2 for event coverage in M3 | None | In Progress |
| 7 | Deploy Hanmoto and prove the publication use cases | [docs/plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md](../plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md) | EP-3, EP-4 and EP-5 standalone work for standalone acceptance. EP-6 and Kikan integration for portfolio acceptance | None | In Progress |

## Dependency Graph

EP-1 provides the reproducible shell, six packages and migrated test database. EP-2 M1 fixes canonical identity and byte fixtures. At that point EP-2 M2 (revision decisions) and EP-3 M1 (storage conformance) can proceed independently. Both feed EP-3 M2, where PostgreSQL and the filesystem first publish and recover a revision together.

After EP-3 M2, EP-3 M3 can finish the Unkai adapter while EP-4 M1 exercises the management path over local storage. EP-5 M1 needs EP-4 M1’s authorized revision lookup. It can overlap EP-4 M2’s CLI work. EP-5 M2 extends the CLI after standalone Shomei and En management is accepted. EP-6 M1 starts after EP-4's standalone management binding, with stable CLI and project authorization seams. EP-6 M2 gives Mori its association feed and resolver. EP-6 M3 exercises real share facts once EP-5 M2 is accepted. EP-7 packages the resulting implementations and verifies them together. An unresolved provider capability blocks its live gate, independently of local test results.

## Integration Points

| Shared contract | Owner | Consumer and first proof |
|---|---|---|
| Seihou ledger/config, six package roots, Nix shell and outputs, base justfile, Settei wiring, migration composition and scratch database | EP-1 | Feature owners add component-specific recipes, settings and app migrations within this layout. EP-7 deploys the same migration plan and package selection. |
| Keiro workspace, Publication stream, operation receipt, manifest encoding and digest, revision/addressing and lifecycle projections | EP-2 | EP-3 consumes a known manifest before implementing GCS. EP-4 exercises one actual command/replay. EP-5/6 add share and association members/commands and migrations through the owning workspace. |
| Staging and publication operation, reference fencing and reclamation, canonical text map, read-only manifest/blob port | EP-3 | EP-4 publishes through the local adapter. EP-5 serves those same bytes and text positions. EP-7 exercises the Unkai implementation using deployed credentials. |
| Management route tree, OpenAPI export, En actor/target checks, result shape, CLI root and skill | EP-4 | EP-5 extends share, grant and follow-count fields. EP-6 extends project operations and flags. Regenerate the same schema and typed client after either extension. |
| Grant claims and key overlap, share lifecycle, permitted shell origins, cache bounds and selection bridge | EP-5 | EP-4’s viewer URL reaches the member shell. EP-7 verifies host binding, iframe and full-screen behavior, key rotation and withdrawal with the real shell. |
| Optional project mapping, portable references, public event encodings and delivery checkpoints | EP-6 | EP-7 resolves a pinned revision via Mori and verifies share/revoke history with Kawa. Private streams remain service owned. |
| Typed workloads, identity, TLS, keys, deployment acceptance evidence | EP-7 | Nagare owns resource APIs, Kikan owns the member shell and portfolio acceptance. Hanmoto supplies reproducible evidence for both use cases. |

Carry durable decisions into docs/adr/ during implementation. EP-2 owns identity and canonicalization. EP-3 owns crash recovery across database and bucket, Unkai selection, and deletion races. EP-5 owns the content trust boundary, sandbox/network/PSL policy, cache and revocation limits. EP-6 owns the optional reference and integration-event contract. Keep provisional settings configurable. At final acceptance review the child Decision Logs and promote cross-plan decisions using agents/skills/exec-plan/ADR.md.

## Progress

EP-1 through EP-3 are complete. The service boots on migrated PostgreSQL. Publication commands use a replayable stream with version-checked projections and operation receipts. Tests cover local publish recovery and the Unkai object and signing requests. Live dependencies include mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6, mori://shinzui/mori/okf/improvement-requests/concepts/IR-74 and mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55. Completion requires the §13 evidence for mori://shinzui/kikan/okf/use-cases/concepts/UC-42 and mori://shinzui/kikan/okf/use-cases/concepts/UC-43.

EP-4 has local HTTP and CLI evidence and a publication schema and adapter verified against a disposable En deployment. The packaged standalone management path passed with real person, machine and delegated credentials against the implemented contract in mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1. EP-5 completed the standalone viewer and guest-link milestone with real providers and Chromium in a disposable stack. The Kikan integration additionally needs the Kikan-En proof contract in mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6, still proposed on 2026-11-28, and the member viewer in mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18, also proposed. The Meibo accountable-owner read in mori://shinzui/meibo/okf/improvement-requests/concepts/IR-3 is now completed. EP-6 M1 is complete. Publications associate with canonical Mori projects, `moriUri` is populated, and the standalone discussion lookup reads the stored association. EP-6 M2 is also complete. A least-privilege indexer pages commit-ordered association changes with tombstones and resolves current and pinned revisions, and the [Mori consumer fixture](../../tests/fixtures/mori-association-feed/v1.json) records the contract. EP-6 M3's producer side is complete. The `hanmoto.v1` facts are appended to a commit-ordered log in their committing transactions. `GET /v1/events` serves it to an `event_reader` principal. The optional Shibuya-supervised `hanmoto-worker` relays it to Redpanda at least once and in per-publication order, without erasable data or credentials, and without the worker nothing writes the Kafka outbox. M3 stays open for Kawa's consumer-owned mapping evidence in mori://shinzui/kawa/okf/improvement-requests/concepts/IR-7, which is proposed, and for the Kizashi trigger agreement. On 2026-11-28 `c5e88cc` was released on Labs with Kafka disabled, serving the association routes and the HTTP event feed; see [the release evidence](../acceptance/2026-11-28-labs-events-release.md). EP-7 must still provision a Nagare Redpanda broker and deploy `hanmoto-worker` before Kafka consumers can integrate. Mori delivered mori://shinzui/mori/okf/improvement-requests/concepts/IR-74 on 2026-11-30 under mori://shinzui/mori/plans/353-resolve-hanmoto-publications-and-pinned-revisions-through-mori. It now consumes EP-6's association feed and resolves `publications` URIs, including pinned revisions, against the [Mori consumer fixture](../../tests/fixtures/mori-association-feed/v1.json). Labs still leaves Hanmoto unbound from Mori. The shared registry resolves project references only for its operator and registry administrators, and mori://shinzui/mori/okf/improvement-requests/concepts/IR-75, which is proposed, asks for a visibility-scoped resolver for read principals. EP-7 has disposable standalone flow evidence and package configuration checks. mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55 completed on 2026-11-26. Hanmoto now declares its Nagare bucket, key set, app database and application, reads the platform's bindings, and passes a context-free render check under Nagare 0.29.0. On 2026-11-26 Hanmoto was deployed on the labs intranet with its bucket, key set, database, En tenant and content route. See [the deployment evidence](../acceptance/2026-11-26-labs-intranet-deployment.md). With Shomei v0.4.0.0 on the intranet, EP-7 M1 is complete: an agent published through signed uploads, the gateway identity was refused writes, and a key rotation passed under traffic. The person, delegated and guest flows on that deployment need the owner's passkey session. The portfolio run also requires EP-6.

## Surprises & Discoveries

On 2026-11-24, mori://shinzui/unkai published version `0.1.0.1` of its runtime, core and GCS bindings on Hackage. The [storage ExecPlan](../plans/3-publish-verified-revisions-with-local-storage-and-unkai.md) uses that release as the baseline for Cabal and Nix and owns verifying the adapter’s conditional writes and signing integration. EP-7 verifies a live signed upload with the deployed workload identity.

The publication relationship contract and accountable-owner lookup are missing from the current provider interfaces. [FRIC-5](../friction-log/5-kikan-en-has-no-released-hanmoto-publication-authorization-contract.md) and [FRIC-6](../friction-log/6-meibo-principal-reads-omit-the-accountable-agent-owner.md) record the interfaces and evidence.

Nagare's cloud bucket credential is a workload identity federation configuration that Unkai 0.1.0.1 cannot read. Hanmoto carries the token exchange until Unkai does. Nagare's local contexts bind an S3 store that Hanmoto has no adapter for, so storage acceptance is cloud only. [FRIC-12](../friction-log/12-unkai-cannot-read-a-workload-identity-federation-credential.md) and [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) record both.

Shomei now exposes verified session kind at its introspection endpoint. Hanmoto exercised the provider implementation from source because the latest release tag predates the contract. [FRIC-9](../friction-log/9-shomei-access-introspection-omits-session-kind.md) records the resolution.

## Decision Log

- 2026-11-24. Bootstrap via mori://shinzui/seihou-modules/seihou/modules/haskell-keiro-project and its mori://shinzui/seihou-modules/seihou/modules/nix-haskell-flake dependency. Enable OKF, PostgreSQL and process-compose. PostgreSQL serves both runtime infrastructure and application projections. Add other local services only when an adopted transport or a real dependency needs them.
- 2026-11-24. Use a filesystem adapter for early transaction and revocation tests and Unkai for the deployment adapter. A real keyless GCS upload is a release condition. This keeps cloud provisioning from blocking the first end-to-end local publish.
- 2026-11-24. Keep the gateway and CLI as separate executable components within the six application packages. This preserves the runtime package standard while giving the gateway a read-only identity and a boot path independent of the management API.

- 2026-11-28. Align EP-6's registry dependency with its 2026-11-27 Decision Log entry. It starts after EP-4's standalone management binding, which was accepted on 2026-11-25. EP-4 stays In Progress only for the Kikan binding. Association, the Mori feed and events have no Kikan prerequisite, so treating all of EP-4 as the gate had no technical basis.

## Outcomes & Retrospective
