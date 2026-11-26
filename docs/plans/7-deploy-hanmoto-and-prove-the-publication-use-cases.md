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
    - model: "claude-fable-5-2"
      harness: "claude-code"
      at: 2026-11-26T14:49:48Z
      mode: "implement"
      note: "Declare the Nagare deployment, consume platform buckets and key sets, and add the context-free render check"
---

# Deploy Hanmoto and prove the publication use cases

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Operators can deploy Hanmoto with private GCS storage, isolated content origins and rotated keys, then demonstrate the initial release with a real agent and guest. The acceptance matrix in §13 of the [initial specification](../initial-spec.md) defines completion.

## Progress

- [x] M1. Typed resources and separate workload identities pass render, preflight and disposable deployment checks. The packaged API selects filesystem or keyless GCS signing through Settei. The API and gateway export deployment contracts and validate proposed settings locally. On 2026-11-26 the declarations in `nagare/` rendered under Nagare 0.29.0 and both executables accepted the rendered settings (`just deployment-render-test`). The image definition evaluates for `x86_64-linux`. The image built for `x86_64-linux` in a local Apple container under Rosetta. On 2026-11-26 the bucket, key set, app database, image and application reviews were accepted on the labs intranet, migrations ran as the release hook, and the API, the gateway and the wildcard content route are live. See [the deployment evidence](../acceptance/2026-11-26-labs-intranet-deployment.md). After the intranet moved to Shomei v0.4.0.0 the same day, a machine session published through signed uploads, the gateway's identity was refused a write and a delete, and a key rotation passed under traffic with no restart.
- [ ] M2a. A real person, agent and guest complete the standalone publish, view and share flows with Shomei and En. The real providers, PostgreSQL, packaged binaries and Chromium passed those flows in the disposable filesystem stack. On 2026-11-26 the agent flow passed on the labs intranet. The person and guest flows there need the owner's passkey session.
- [ ] M2b. The Kikan integration completes both portfolio use cases with the specified failure, revocation and isolation evidence.

## Surprises & Discoveries

mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55 completed on 2026-11-26 and Nagare 0.29.0 carries it. [FRIC-10](../friction-log/10-nagare-application-schemas-lack-the-hanmoto-cloud-resources.md) is resolved.

A cloud bucket binding gives the workload a workload identity federation credential configuration, which Unkai 0.1.0.1 cannot read. Hanmoto performs the token exchange and feeds Unkai a token file. See [FRIC-12](../friction-log/12-unkai-cannot-read-a-workload-identity-federation-credential.md).

A local Nagare context binds the bucket to its packaged S3 store. Hanmoto has GCS and filesystem adapters, so the API and gateway refuse that binding at configuration check. The storage path can only be proven on a cloud context.

The key set publishes three keys during a rotation (next, active and previous). The gateway's verifier set was bounded at two and now admits four.

The guest share shell is served by the API under its own Host. A content route owns every host of its domain, so the share host sits outside the content domain, beside the viewer host.

An application's service cannot bind an app database. Only its pre-deploy hooks can. The API reads the runtime Secret through an external Secret dependency. See [FRIC-13](../friction-log/13-an-application-s-service-cannot-bind-an-app-database.md).

The intranet serves Shomei and En only inside the cluster, so the two provider origins accept cluster service HTTP. The platform Shomei predates session-kind introspection. Its reply carries the expected issuer, audience and scope and no `session_kind`, so the API answered every token with 503 until the intranet ran Shomei v0.4.0.0, which Nagare 0.30.0 carries.

`roles/storage.objectViewer` lets the gateway's account list the bucket as well as read objects. The gateway never lists.

Nix under Rosetta in an Apple container cannot load its seccomp filter. The image build sets `filter-syscalls = false` and `sandbox = false` inside the container.

The selected runtime generation retains `x86_64-linux` and `aarch64-darwin`. The image output does not evaluate for `aarch64-linux`, so a local Apple container cannot build it natively.

The bucket and key set first used the names `publications` and `view-grants`. A bucket name is shared across a context, and on the throwaway local context `mp39` those names belonged to another application, so the plans were refused. They are now `hanmoto-publications` and `hanmoto-view-grants`. On 2026-11-26 read-only `bucket plan` and `keyset plan` runs against `mp39` with nagarectl 0.29.0 listed only creations. Nothing was applied.

## Decision Log

- 2026-11-25. The standalone API selects the real Unkai reader, writer and V4 upload signer when GCS is configured. The gateway consumes the same bucket with the separate read-only adapter. See [the storage ADR](../adr/004-bind-object-operations-to-generations.md).
- 2026-11-26. Declare one Nagare application with three workloads on one image, read the platform's bucket and key set bindings under their own names, and reread the key set every 30 seconds. Use an app database on a shared server so the release hook holds the migration credential and the API the runtime credential. The worker executable is absent from the declaration until [docs/plans/6-associate-mori-projects-and-deliver-publication-events.md](6-associate-mori-projects-and-deliver-publication-events.md) adds one. See [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md).
- 2026-11-26. Run the live deployment on the labs intranet with the platform's Shomei and an En tenant named `hanmoto`, and serve content from `hanmoto-content.topagentnetwork.net`. That domain is a sibling of the base domain under the same registrable domain. It satisfies Nagare's content domain rule and is weaker than the separate registrable domain the specification asks for. The user chose both on 2026-11-26.

## Outcomes & Retrospective

The disposable stack ran `just share-test` with real identity and authority services, API and CLI, signed filesystem storage, and Chromium over fixture TLS. The API and gateway validated synthetic deployment settings without reaching providers. Live bucket writes, key rotation and workload rights remain deployment criteria.

The key set reader passed against a document a Nagare rotator published. The credential exchange passed against a fixture for the Security Token Service and IAM Credentials using the configuration shape Nagare writes. Neither has run against Google.

## Context and Orientation

This repository owns service packaging, deployment declarations, configuration and acceptance evidence. mori://shinzui/nagare owns resource provisioning. Review mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55, mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6 and mori://shinzui/mori/okf/improvement-requests/concepts/IR-74 for actual capability status. An open request describes a contract and cannot prove readiness. The member viewer is owned by mori://shinzui/kikan/docs/hanmoto-publication-boundary. Consult mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-1, mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3, mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-5 and mori://shinzui/keiro-runtime-patterns/docs/config-deployment-preflight. No local ADR existed at creation.

## Plan of Work

M1. Inspect a current Nagare application declaration via Mori and select the supported application manifest path for this checkout. Build Linux images for hanmoto-server, hanmoto-gateway, hanmoto-worker and the migration job from the tested Cabal/Nix selection. On macOS use a local Apple Linux container if it meets the build requirements. Compare the executables’ Settei schemas to the declared settings. Render typed PostgreSQL and selected worker transport, app/share host routing, wildcard TLS and DNS preserving Host on a dedicated registrable content domain. Declare one private uniform-access GCS bucket with public access prevention, object versioning off and staging lifecycle. Assign the API object read/write and self signBlob, the gateway read-only object access and only public verifier material, and workers the specific cleanup/publisher privileges they require. Deliver active/previous Ed25519 keys with rotation overlap. Deploy migrations before traffic. Probe readiness and withdrawal while rotating and restarting workloads. Exercise an actual signed PUT from a nonprivileged upload client, then read back and verify the staged bytes through Unkai. Confirm gateway write is denied and gateway boots without DB/En access.

M2a. Prove standalone publishing, viewing and sharing through Hanmoto’s API, CLI and viewer, with Shomei and En as the identity and authority services. Run with Kikan, Meibo, Mori and Kawa absent. Verify the standalone cases in §13 first.

M2b. For the Kikan deployment, create a repeatable runner and evidence index under tests/acceptance and docs/acceptance. Take endpoints, project, bucket prefix, principals and test credentials from the provisioned environment. Record revisions of services, effective policies, timestamps, event IDs and sanitized request outcomes. Exercise the full positive and negative scenarios of mori://shinzui/kikan/okf/use-cases/concepts/UC-42 and mori://shinzui/kikan/okf/use-cases/concepts/UC-43. Use real Shomei machine/delegation tokens, Meibo ownership, En checks, the Kikan member shell, deployed Nagare resources, Mori resolution and the guest browser flow. Check the §13 matrix row by row against evidence and record any unavailable owner with its exact dependency. Confirm Kawa receives authorized share/revoke activity. Preserve deterministic local suites so provider outages can be distinguished from service regressions.

## Concrete Steps

From the root, implement the named project recipes around the released Nagare tooling and the provisioned test environment. [Deploy Hanmoto on Nagare](../user/deploy-on-nagare.md) lists the reviews that provision a context. They replace the earlier `deployment-preflight` recipe, because each review needs the operator's context and an explicit apply. Document required environment keys in the test runner. A missing live dependency must make its acceptance target incomplete.

```bash
nix flake check
NAGARECTL=/path/to/nagarectl nix develop -c just deployment-render-test
nix develop -c just acceptance-uc42
nix develop -c just acceptance-uc43
```

## Validation and Acceptance

UC-42 must publish a file and directory, demonstrate owner/editor and recorded session, pin revision 1, publish revision 2, reject a stale precondition with actual current, accept identical content without appending, reject invalid bytes, roll current back, reject unauthorized detail/listing and association, resolve both Mori URIs, report withdrawal, and publish during a Mori outage. Prove an invalid upload makes no visible revision and leaves no manifest. Observe rather than infer the cache bound and deletion of unshared bytes. UC-43 covers pinned and explicit follow-current behavior, active external link count, unauthorized external share, expiry, revocation bounds, archive and withdrawal, indistinguishable invalid tokens and guest isolation. Use a real browser with two publications and member credentials on the application host. Test En, storage and Mori outages separately. Retain links to redacted evidence and mark the scenario pending whenever a fake replaces a required participant.

## Idempotence and Recovery

Run in a disposable deployment or dedicated test namespace and object prefix. Retry using operation keys and independently verified fixture identities. Roll back service binaries only across compatible schema/event versions. Review resource changes that affect existing data. Capture the failure and retain the previous working configuration when an owner capability is unavailable.

## Interfaces and Dependencies

The full Kikan acceptance run follows [docs/plans/3-publish-verified-revisions-with-local-storage-and-unkai.md](3-publish-verified-revisions-with-local-storage-and-unkai.md), [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md), [docs/plans/5-serve-isolated-revisions-and-revocable-guest-links.md](5-serve-isolated-revisions-and-revocable-guest-links.md) and [docs/plans/6-associate-mori-projects-and-deliver-publication-events.md](6-associate-mori-projects-and-deliver-publication-events.md) complete, including the domain and tooling they depend on. For standalone acceptance, require the standalone parts of EP-4 and EP-5, the publication schema in En, Shomei credentials and equivalent deployment infrastructure. For the Kikan deployment, require the full integration coverage, including EP-6, the Nagare configuration, the member viewer in mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18, the Kikan-En proof contract, Meibo ownership and Mori resolution. A rendered plan or passing fake cannot close these gates. For local role/config contracts use mori://shinzui/haskell-jitsurei/docs/api-health-endpoints. At completion distill durable deployment and trust decisions into docs/adr/ following agents/skills/exec-plan/ADR.md.
