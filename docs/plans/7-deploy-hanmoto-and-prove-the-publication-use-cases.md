---
id: 7
slug: deploy-hanmoto-and-prove-the-publication-use-cases
title: "Deploy Hanmoto and prove the publication use cases"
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
      at: 2026-11-25T13:09:40Z
      mode: "update"
      note: "Define standalone acceptance with Shomei and En and scope Kikan dependencies to its integration."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T15:42:59Z
      mode: "implement"
      note: "Wire GCS signing and export role configuration contracts while recording remaining cloud gates"
---

# Deploy Hanmoto and prove the publication use cases

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Operators can deploy Hanmoto with private GCS storage, isolated content origins and rotated keys, then demonstrate the initial release with a real agent and guest. The acceptance matrix in §13 of the [initial specification](../initial-spec.md) defines completion.

## Progress

- [ ] M1. Typed resources and separate workload identities pass render, preflight and disposable deployment checks. The packaged API selects filesystem or keyless GCS signing through Settei. The API and gateway export deployment contracts and validate proposed settings locally. The Nagare render and live signed upload are pending.
- [ ] M2a. A real person, agent and guest complete the standalone publish, view and share flows with Shomei and En. The real providers, PostgreSQL, packaged binaries and Chromium passed those flows in the disposable filesystem stack. The deployment infrastructure check remains open.
- [ ] M2b. The Kikan integration completes both portfolio use cases with the specified failure, revocation and isolation evidence.

## Surprises & Discoveries

Nagare's reviewed `Application` currently declares one HTTP service, workers, databases, brokers and tasks. The private bucket, per-workload signing and isolated wildcard content route in mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55 remain proposed. [FRIC-10](../friction-log/10-nagare-application-schemas-lack-the-hanmoto-cloud-resources.md) records the render blocker.

## Decision Log

- 2026-11-25. The standalone API selects the real Unkai reader, writer and V4 upload signer when GCS is configured. The gateway consumes the same bucket with the separate read-only adapter. See [the storage ADR](../adr/004-bind-object-operations-to-generations.md).

## Outcomes & Retrospective

The disposable stack ran `just share-test` with real identity and authority services, API and CLI, signed filesystem storage, and Chromium over fixture TLS. The API and gateway validated synthetic deployment settings without reaching providers. Live bucket writes, key rotation and workload rights remain deployment criteria.

## Context and Orientation

This repository owns service packaging, deployment declarations, configuration and acceptance evidence. mori://shinzui/nagare owns resource provisioning. Review mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55, mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6 and mori://shinzui/mori/okf/improvement-requests/concepts/IR-74 for actual capability status. An open request describes a contract and cannot prove readiness. The member viewer is owned by mori://shinzui/kikan/docs/hanmoto-publication-boundary. Consult mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-1, mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3, mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-5 and mori://shinzui/keiro-runtime-patterns/docs/config-deployment-preflight. No local ADR existed at creation.

## Plan of Work

M1. Inspect a current Nagare application declaration via Mori and select the supported application manifest path for this checkout. Build Linux images for hanmoto-server, hanmoto-gateway, hanmoto-worker and the migration job from the tested Cabal/Nix selection. On macOS use a local Apple Linux container if it meets the build requirements. Compare the executables’ Settei schemas to the declared settings. Render typed PostgreSQL and selected worker transport, app/share host routing, wildcard TLS and DNS preserving Host on a dedicated registrable content domain. Declare one private uniform-access GCS bucket with public access prevention, object versioning off and staging lifecycle. Assign the API object read/write and self signBlob, the gateway read-only object access and only public verifier material, and workers the specific cleanup/publisher privileges they require. Deliver active/previous Ed25519 keys with rotation overlap. Deploy migrations before traffic. Probe readiness and withdrawal while rotating and restarting workloads. Exercise an actual signed PUT from a nonprivileged upload client, then read back and verify the staged bytes through Unkai. Confirm gateway write is denied and gateway boots without DB/En access.

M2a. Prove standalone publishing, viewing and sharing through Hanmoto’s API, CLI and viewer, with Shomei and En as the identity and authority services. Run with Kikan, Meibo, Mori and Kawa absent. Verify the standalone cases in §13 first.

M2b. For the Kikan deployment, create a repeatable runner and evidence index under tests/acceptance and docs/acceptance. Take endpoints, project, bucket prefix, principals and test credentials from the provisioned environment. Record revisions of services, effective policies, timestamps, event IDs and sanitized request outcomes. Exercise the full positive and negative scenarios of mori://shinzui/kikan/okf/use-cases/concepts/UC-42 and mori://shinzui/kikan/okf/use-cases/concepts/UC-43. Use real Shomei machine/delegation tokens, Meibo ownership, En checks, the Kikan member shell, deployed Nagare resources, Mori resolution and the guest browser flow. Check the §13 matrix row by row against evidence and record any unavailable owner with its exact dependency. Confirm Kawa receives authorized share/revoke activity. Preserve deterministic local suites so provider outages can be distinguished from service regressions.

## Concrete Steps

From the root, implement the named project recipes around the released Nagare tooling and the provisioned test environment. Document required environment keys in the test runner. A missing live dependency must make its acceptance target incomplete.

```bash
nix flake check
nix develop -c just deployment-render-test
nix develop -c just deployment-preflight
nix develop -c just acceptance-uc42
nix develop -c just acceptance-uc43
```

## Validation and Acceptance

UC-42 must publish a file and directory, demonstrate owner/editor and recorded session, pin revision 1, publish revision 2, reject a stale precondition with actual current, accept identical content without appending, reject invalid bytes, roll current back, reject unauthorized detail/listing and association, resolve both Mori URIs, report withdrawal, and publish during a Mori outage. Prove an invalid upload makes no visible revision and leaves no manifest. Observe rather than infer the cache bound and deletion of unshared bytes. UC-43 covers pinned and explicit follow-current behavior, active external link count, unauthorized external share, expiry, revocation bounds, archive and withdrawal, indistinguishable invalid tokens and guest isolation. Use a real browser with two publications and member credentials on the application host. Test En, storage and Mori outages separately. Retain links to redacted evidence and mark the scenario pending whenever a fake replaces a required participant.

## Idempotence and Recovery

Run in a disposable deployment or dedicated test namespace and object prefix. Retry using operation keys and independently verified fixture identities. Roll back service binaries only across compatible schema/event versions. Review resource changes that affect existing data. Capture the failure and retain the previous working configuration when an owner capability is unavailable.

## Interfaces and Dependencies

The full Kikan acceptance run follows [docs/plans/3-publish-verified-revisions-with-local-storage-and-unkai.md](3-publish-verified-revisions-with-local-storage-and-unkai.md), [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md), [docs/plans/5-serve-isolated-revisions-and-revocable-guest-links.md](5-serve-isolated-revisions-and-revocable-guest-links.md) and [docs/plans/6-associate-mori-projects-and-deliver-publication-events.md](6-associate-mori-projects-and-deliver-publication-events.md) complete, including the domain and tooling they depend on. For standalone acceptance, require the standalone parts of EP-4 and EP-5, the publication schema in En, Shomei credentials and equivalent deployment infrastructure. For the Kikan deployment, require the full integration coverage, including EP-6, the Nagare configuration, the member viewer in mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18, the Kikan-En proof contract, Meibo ownership and Mori resolution. A rendered plan or passing fake cannot close these gates. For local role/config contracts use mori://shinzui/haskell-jitsurei/docs/api-health-endpoints. At completion distill durable deployment and trust decisions into docs/adr/ following agents/skills/exec-plan/ADR.md.
