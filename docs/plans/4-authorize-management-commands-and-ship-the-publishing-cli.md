---
id: 4
slug: authorize-management-commands-and-ship-the-publishing-cli
title: "Authorize management commands and ship the publishing CLI"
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
      at: 2026-11-25T05:26:10Z
      mode: "implement"
      note: "Implement and test the management HTTP boundary and publishing client"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T13:09:40Z
      mode: "update"
      note: "Define standalone acceptance with Shomei and En and scope Kikan dependencies to its integration."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T13:56:13Z
      mode: "implement"
      note: "Verify standalone En publication authority and record the remaining Shomei prerequisite"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T15:28:52Z
      mode: "implement"
      note: "Bind and verify the packaged standalone service with Shomei session introspection and En provisioning"
---

# Authorize management commands and ship the publishing CLI

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

People and agents can publish and manage revision history under their real authority. The agent-facing CLI returns machine-readable identities and a viewer URL. See §§4, 7, 8 and 12 of the [initial specification](../initial-spec.md).

## Progress

- [x] M1. The typed management API accepts authorized identities from the local authority fixture, publishes locally and denies unauthorized detail and listings. EP-5 M1 can use the accepted local revision lookup.
- [x] M2. The CLI publishes a single HTML file or directory, reports precondition failures and can inspect or roll back history.
- [x] Bind standalone management to Shomei and En. On 2026-11-25 the packaged CLI, server and gateway published and opened revisions for interactive, machine and delegated sessions from real Shomei and En services.
- [ ] Bind the Kikan integration to its forwarded proof and Meibo directory contracts.

## Surprises & Discoveries

The current Kikan-En action client verifies a closed action vocabulary for the Shikigami audience. The publication roles and proof contract in mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6 remain proposed. The current Meibo principal read exposes lifecycle and credential linkage. Its owner route sets ownership, and the principal payload omits the accountable owner. See [FRIC-5](../friction-log/5-kikan-en-has-no-released-hanmoto-publication-authorization-contract.md) and [FRIC-6](../friction-log/6-meibo-principal-reads-omit-the-accountable-agent-owner.md).

The Servant client checks the verb’s shared media list before decoding its response alternative. The API lists JSON and problem JSON and pins each response to its own media type. See [FRIC-7](../friction-log/7-generated-multiverb-clients-reject-an-unlisted-problem-media-type.md).

The Shomei v0.3.0.1 tag verifies access tokens through introspection and returns `sub`, `sid`, `iss`, `aud`, `exp`, scope and optional `act`. It omits session kind from both introspection and current-session replies. Machine sessions use a backing user as their subject and can have no `act`, like interactive sessions. [FRIC-9](../friction-log/9-shomei-access-introspection-omits-session-kind.md) is tracked by mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1.

## Decision Log

- 2026-11-25. Journal publication creation and role writes before applying provider relationships. Expose creation only after owner provisioning. Finish an owner transfer by committing its replayable owner fact and journal result together. See [ADR 005](../adr/005-gate-management-on-publication-authority.md).
- 2026-11-25. The standalone schema checks creation against `publication_policy:hanmoto`. Use En's fully consistent reads and atomically batch owner changes. Keep identity and active-subject resolution at the Shomei integration boundary. See [ADR 005](../adr/005-gate-management-on-publication-authority.md).

## Outcomes & Retrospective

The local HTTP suite covers direct and forwarded calls, forged proof, team access, missing owner, failed relationship writes with replay, filtered paging, denied history, owner transfer, erasure authority and session data after projection rebuild. The CLI runner uses the packaged executable against that service for single-file and directory publishes, exact retries, a labelled revision, rollback, a stale precondition, a draft without changing current, and input limits. The real En test proved creation permissions, team access, lookup across 101 visible publications, and ownership transfer and replay. The production executable now accepts the trusted introspection evidence, checks member eligibility in En and resolves the accountable owner for a provisioned agent. The disposable run verified scope rejection, refresh token rejection, wrong audience, session revocation, permission isolation and provider outages. The delegated session record retained both verified identities. The run built Shomei from commit `3e82a265a71851220973c931a207363c4239cb01` because its latest release tag still predates session-kind introspection.

## Context and Orientation

Begin with [docs/plans/3-publish-verified-revisions-with-local-storage-and-unkai.md](3-publish-verified-revisions-with-local-storage-and-unkai.md) M2, which supplies the verified local publisher and migrated PostgreSQL history. Put wire types in hanmoto-api, handlers in hanmoto-server, and Servant client and CLI in hanmoto-client. Keep the route tree and OpenAPI export authoritative for all later extensions. Consult mori://shinzui/haskell-jitsurei/docs/api-servant-routes, mori://shinzui/haskell-jitsurei/docs/api-rfc9457-problem-details and mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-5. The trust boundary is mori://shinzui/kikan/docs/architecture-atlas and the role schema request is mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6. No local ADR existed at creation.

## Plan of Work

M1. Bind direct person and agent calls to the current Shomei and En contracts through Mori. Verify the identity and acting session and check En for every direct action. Give standalone deployments an owner provisioning policy based on their verified subjects and loaded publication schema. For the optional Kikan integration, verify the Shomei bearer and short-lived X-En-Biscuit together, binding subject, target, permission, audience, expiry and schema. Resolve the directory principal and use Meibo’s accountable owner for an agent-created publication in that deployment. Grant the accountable owner the owner relation and the agent editor. Handle retirement, team roles and ownership transfer through the deployment’s authority policy. Persist audit intent for role changes and reconcile retryable En writes. Keep a partially provisioned publication inaccessible until its relationships are established.

Expose create/prepare/upload/publish, current/history/labels, role management, withdrawal, archive/restore, erase, and detail/list queries. Use the configured En service for authorization. Kikan deployments use mori://shinzui/kikan-en for their relationship schema. Verify a scoped decision at each boundary, including retry/result reads. Ask En for a fresh decision for a new target or action, a direct call, or a revocation-sensitive operation. Use lookup to constrain the authorized set before count, paging or title projection. Check history/current/label eligibility for the target revision. Require can_erase for erasure. Treat unavailable authorization as an explicit dependency error. Return a typed published result including identities, sequence, digest, viewer URL and optional association, and typed conflict with actual current. Add the minimal publisher/client round trip in this milestone. Use a trusted configurable shell base to form the URL.

M2. Implement hanmoto publish <path>, --publication, --title, --message, --expected-current and --no-set-current. Keep project/slug flags for the association extension described below. Traverse directory assets beneath the input root, reject escaping symlinks and duplicate canonical paths, and package a single HTML file with an explicit entry. Reuse the canonical codec, upload only missing digests and keep an operation key across network retries. Implement hanmoto revisions and hanmoto current set. Use Settei CLI precedence for endpoint/credentials and separate JSON stdout from errors on stderr. Ship an agent skill showing the commands, revision conflict recovery, and the grant-based viewer flow. The share and association owners extend this same CLI.

## Concrete Steps

From the repo root in nix develop, add management acceptance fixtures to the seeded HTTP workspace and an isolated CLI test runner. Use a disposable migrated database, temporary storage and test identity/authorization services.

```bash
just build
just openapi
just openapi-check
just management-test
just cli-publish-test
cabal run hanmoto -- publish --help
cabal run hanmoto -- revisions --help
cabal run hanmoto -- current set --help
```

For the En adapter check, run a disposable En deployment and load [the publication schema](../../config/publication.en). The integration test seeds the global creation policy and writes test publications to that deployment. Provide its base URL through `HANMOTO_TEST_EN_URL` and its write credential through `HANMOTO_TEST_EN_KEY`, then run `just management-test`. The 2026-11-25 run used upstream mori://shinzui/en at commit `5bb3f80d2bd54854c2d875bd89183d08d59b2106`.

To exercise the packaged standalone path, pass the binary paths in `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER`, `EN_MIGRATE`, `HANMOTO_SERVER`, `HANMOTO_MIGRATE`, `HANMOTO_GATEWAY` and `HANMOTO_CLI`. Run the disposable test from the repository root.

```bash
python3 tests/acceptance/standalone-management.py
```

## Validation and Acceptance

The CLI suite publishes one file and a multi-asset directory, reads an older labelled revision, rolls back, retries an identical request, and reports the actual current on a stale precondition. Check JSON types and that input or API limits identify the rejected limit. Prove standalone publishing and management through Shomei and En with the Kikan components and Meibo absent. The HTTP suite tests direct and forwarded callers, an untrusted forwarded header, team access, missing owner, denied history, failed En writes and unavailable En. An unauthorized detail leaks no title and pagination leaks no hidden totals. Confirm the recorded agent and session survive projection rebuild. Final real identity-provider and browser evidence belongs to deployment.

## Idempotence and Recovery

Use durable command receipts and replay-safe relationship mutations. Reconcile interrupted owner provisioning before exposing the object. Retry uncertain uploads with the same operation key. Never print credential material in debug output or fixture transcripts.

## Interfaces and Dependencies

Hard prerequisite is [docs/plans/3-publish-verified-revisions-with-local-storage-and-unkai.md](3-publish-verified-revisions-with-local-storage-and-unkai.md) M2. Keep an authorized actor and target-revision decision interface in Hanmoto.Publication handlers for the grant and project extensions. En owns permissions and mori://shinzui/shomei authenticates callers. The optional Kikan integration resolves directory principals and accountable owners through mori://shinzui/meibo. [docs/plans/5-serve-isolated-revisions-and-revocable-guest-links.md](5-serve-isolated-revisions-and-revocable-guest-links.md) adds share commands and the guest URL. [docs/plans/6-associate-mori-projects-and-deliver-publication-events.md](6-associate-mori-projects-and-deliver-publication-events.md) supplies --project, --slug and the optional Mori result.
