---
id: 23
slug: control-publication-analytics-and-identify-publications-and-revisions-in-page-views
title: "Control publication analytics and identify publications and revisions in page views"
kind: exec-plan
created_at: 2026-11-30T06:00:12Z
intention: "intention_01m8ngkzw9e3xshgh6yw2rwh6k"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-30T06:00:12Z
---

# Control publication analytics and identify publications and revisions in page views

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A publication manager can switch view analytics off, confirm the setting on the publication, and see who changed it. Other publications can keep reporting. A metrics consumer can group and filter Hanmoto page views by publication or revision ID without parsing viewer URLs. [IR-2](../improvement-requests/control-analytics-per-publication-and-tag-page-views-with-their-publication.md) defines the four acceptance criteria.

## Progress

- [ ] Kansoku accepts a representative Hanmoto page view and returns both identifiers as queryable string properties.
- [ ] A manager can read and change the setting, and each change has one attributable activity entry.
- [ ] The gateway exporter honors the publication setting for member and guest deliveries, including previously issued grants, and the real metrics test distinguishes enabled and disabled publications.

## Surprises & Discoveries

## Decision Log

2026-11-30. Default new and existing publications to enabled at the publication level. The deployment switch remains the outer opt-in. This preserves the current behavior of both enabled and disabled deployments without rewriting old revisions.

2026-11-30. Check the current policy in the asynchronous sender before export. A signed setting captured at grant issuance can outlive an owner’s opt-out. Keep policy storage in management and give the sender only a narrowly authorized read.

## Outcomes & Retrospective

## Context and Orientation

`hanmoto-server/src/Hanmoto/Server/Management.hs` constructs `PublicationDetail` and enforces En permissions. En is the service that decides what a caller can do on a publication. `hanmoto-core/src/Hanmoto/Publication/Activity.hs` persists manager-visible history. [ADR 005](../adr/005-gate-management-on-publication-authority.md) requires fresh mutation authorization. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) distinguishes inherited administrative actions. [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md) ties each history row to its originating change in one database transaction.

The content gateway serves an isolated revision using a signed grant. In `hanmoto-server/gateway/Hanmoto/Gateway.hs`, the optional observer receives an `ArtifactView` with publication, concrete revision and completion time only after a successful entry delivery. In `hanmoto-server/gateway/Hanmoto/Gateway/Kansoku.hs`, a bounded queue feeds a background sender. Its `encodeView` puts the grant-free URL in the event and in `properties.url`. [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) defines a completed view. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) limits gateway credentials. The release fixture in `tests/acceptance/artifact-analytics.py` already checks member and guest deliveries against real metrics grouped by route.

## Plan of Work

**Milestone 1 — Prove the event contract.** In the Kansoku API package (`mori://shinzui/kansoku/packages/kansoku-api`), the module `Kansoku.Event.Registry` declares the built-in version-one `page_view` with a required string URL. Register optional string properties named exactly `publication` and `revision`, preserving URL-only producers. Verify ingest validation and the metrics dimension catalog both recognize them. In Hanmoto’s existing exporter, serialize the verified IDs already present on the observation alongside the existing URL. Extend `hanmoto-server/test/KansokuTest.hs` to inspect the actual outgoing JSON and retry identity. Before expanding the fixture, ingest one such event in a disposable Kansoku account, wait for its writer, and group the page-views metric by each property with an equality filter on publication. Acceptance requires the actual IDs in the result. Coordinate the catalog rollout before enabling the new producer.

**Milestone 2 — Make the setting an audited management operation.** Add `analyticsEnabled` to the detail type in `hanmoto-api/src/Hanmoto/Api/Publication.hs` and define `PUT /v1/publications/{publication}/analytics` with a boolean `analyticsEnabled` body. Return the effective setting on success. Follow the existing authenticated command and idempotency-key convention. In `hanmoto-server/src/Hanmoto/Server/Management.hs` require fresh `manage`, retain the verified actor and administrative marker, and use the same lifecycle restrictions and publication serialization as metadata edits. Add the next migration in `hanmoto-migrations/migrations/application/` for a per-publication preference and the time it most recently changed. Existing publications with no override read as enabled. Commit a changed value, operation receipt and activity row together. Key the row to the source operation, expose the new value through the activity DTO and extend the activity kind filter and decoder. A repeated assignment of the current value produces no second change. Handle erasure under the existing publication lock and clear the setting with the other private projections.

**Milestone 3 — Enforce opt-out and verify delivery.** Give the background sender an internal policy lookup keyed by the publication ID from the verified grant. Implement it at the management service on a workload-authenticated interface returning only the effective boolean and time of the latest transition. Bind it to the configured management origin, authenticate the gateway using a dedicated scoped credential over TLS, and keep it off browser routes. Wire the lookup only on enabled exporters in `hanmoto-server/gateway-app/Main.hs`, `nagare/Config.hs` and the standalone fixture. The gateway needs neither a database credential nor an end-user token. Deny export on lookup error, missing publication, erasure or a disabled value. After re-enabling, skip queued observations completed before the last enable transition. Define the UTC time basis for this comparison in the fixture and operator guide. Check before each send attempt, including retries, with bounded timeouts inside the existing delivery budget. A request already sent to Kansoku may finish after a toggle. Never place lookup or collector latency on the content response thread.

Extend the two-publication exercise in `tests/acceptance/artifact-analytics.py` and `tests/acceptance/artifact-analytics-browser.mjs`. Document API examples and rollout order in `docs/user/publication-api.md`, `docs/user/operate-standalone.md` and `docs/user/deploy-on-nagare.md`. Update the deployment render test for the policy-reader binding and redacted configuration errors. Document the new gateway-to-management dependency in ADR 008.

## Concrete Steps

Run from the Hanmoto repository root. Enter the development shell, regenerate the API schema and run the management, gateway and deployment checks. For the final recipe, configure the disposable HTTPS collector and separate credentials described in the standalone runbook (`KANSOKU_URL`, `KANSOKU_WRITE_KEY`, `KANSOKU_SERVICE_TOKEN`).

```bash
nix develop
just openapi
just openapi-check
just management-test
just gateway-test
just deployment-render-test
just artifact-analytics-test
```

The focused tests should pass with deterministic clocks and a recording sender. The final fixture should return zero after its bounded metrics poll sees exactly the expected deltas.

## Validation and Acceptance

For AC-1 and AC-4, read the default from an existing publication. As its owner switch it off and on with distinct operation keys. Read detail after each write and inspect the activity feed for exactly two changes with the verified actor and the corresponding values. Retry the first operation under its original key and confirm receipt replay cannot undo the later change. A viewer’s write must return 403 and leave both state and activity untouched.

For AC-2, acquire a member grant and a guest link before opting publication A out. With deployment export enabled, use both to complete fresh network loads after opt-out, and read enabled publication B as a positive control. At the recording sender assert zero outgoing events for A, including after a policy timeout; both readers still receive the full entry. Re-enable A and demonstrate a fresh read counts. With deployment export disabled, exercise both settings and verify zero lookup and ingest attempts. Cover a queued retry spanning off and on with a controlled sender and clock.

For AC-3, use fresh IDs for each real run and isolate the account or filter to the test host and source service. Establish baseline counts before switching A off. Query `GET /metrics/page-views` with `groupBy=prop:publication`; only B’s count may rise during the disabled interval. Apply `filter={"dimension":"prop:publication","op":"eq","value":"<B>"}` and `groupBy=prop:revision`; compare the returned revision IDs and counts with completed reads. After re-enabling A and reading again, expect one group per enabled publication. Keep the existing URL and route assertions for older consumers.

## Idempotence and Recovery

Deploy the additive database schema and Kansoku catalog first. Bring up the internal lookup and upgraded exporters before exposing the manager toggle. During a mixed-version rollout, disable deployment export until every active gateway enforces the flag. Use that same switch before rolling back to an older gateway. Keep stored opt-outs through retries and rollbacks. Previously accepted events follow Kansoku’s retention rules. Use isolated credentials, fresh publications and bounded polling for repeatable acceptance.

## Interfaces and Dependencies

Hanmoto owns the publication setting, permission decision, activity and gateway payload. The deployment switch overrides every publication. Kansoku owns schema registration and property-based metric queries (`mori://shinzui/kansoku/apis/kansoku-api`). Use the separate metrics credential only from the acceptance harness. The originating console plan is `mori://shinzui/hanmoto-ui/plans/6-show-kansoku-view-analytics-for-publications`.
