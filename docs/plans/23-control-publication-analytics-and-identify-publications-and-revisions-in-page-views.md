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
  reviews:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-12-01T08:17:43Z
      verdict: "changes-requested"
      note: "Original draft would modify a released Kansoku schema and omit the activity constraint, receipt replay semantics and policy cutoff proof."
  revisions:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-12-01T08:18:28Z
      mode: "update"
      note: "Apply review findings on page_view v2 rollout, activity migration, receipt replay, policy enforcement and acceptance."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-02T01:45:28Z
      mode: "implement"
      note: "Implement the page-view schema and publication analytics policy across collector, management, gateway and deployment."
---

# Control publication analytics and identify publications and revisions in page views

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A publication manager can switch view analytics off, confirm the setting on the publication, and see who changed it. Other publications can keep reporting. A metrics consumer can group and filter Hanmoto page views by publication or revision ID without parsing viewer URLs. [IR-2](../improvement-requests/control-analytics-per-publication-and-tag-page-views-with-their-publication.md) defines the four acceptance criteria.

## Progress

- [x] 2026-12-01. The generated Kansoku contract and live schema endpoint expose both page-view versions. A disposable PostgreSQL and ClickHouse stack accepted v2, explicit v1 and versionless events. Its metrics returned the supplied publication and revision IDs, including under a publication equality filter.
- [x] 2026-12-01. `just management-test` verified the enabled default, owner changes, viewer denial, inherited authority, filtered activity, receipt replay and key conflicts. The disposable fixture compared the persisted cutoff before and after a no-op and verified erasure of the private rows.
- [x] 2026-12-01. `just gateway-test` verified lookup failures, the monotonic cutoff and fresh policy checks on retries. `just artifact-analytics-test` reused member and guest content URLs issued before opt-out and observed full responses with zero collector posts for those deliveries. Kansoku measured publication totals of four and two after re-enable, and the three pinned routes counted three, one and two deliveries. The fixture verified enable confirmation recovery after API restart.

## Surprises & Discoveries

2026-12-01. Kansoku treats even an optional property addition as a new event schema version. The tagged catalog for `mori://shinzui/kansoku/packages/kansoku-api` at `kansoku-api-0.3.0.0` already includes the shared URL-only `page_view` v1. Hanmoto’s [previous acceptance run](21-configure-artifact-analytics-and-verify-counts-in-kansoku.md) used a disposable deployment. Hanmoto originally pinned version 1 in both `encodeView` and its exact-payload test. The provider must publish version 2 before a Hanmoto rollout can emit the two identifiers. See `mori://shinzui/kansoku/okf/adrs/concepts/ADR-7`.

## Decision Log

2026-11-30. Default new and existing publications to enabled at the publication level. The deployment switch remains the outer opt-in. This preserves the current behavior of both enabled and disabled deployments without rewriting old revisions.

2026-11-30. Check the current policy in the asynchronous sender before export. A signed setting captured at grant issuance can outlive an owner’s opt-out. Keep policy storage in management and give the sender only a narrowly authorized read.

2026-12-01. Retitling is permitted for archived publications. The analytics
setter follows the same lifecycle and keeps the workload policy readable
until erasure. The management test exercises the archived setter and
checks the erased publication's policy returns HTTP 404.

## Outcomes & Retrospective

The API exposes the preference in publication detail and commits changes
with attributable activity and an idempotent receipt. The gateway reads
the policy over HTTPS before each attempt. The live fixture verified
policy credential isolation, continued content access during opt-out and
a collector outage, and the removal of private preference and audit rows
on erasure.

Kansoku's live schema check, generation drift check and representative
ingest and query proof passed. Hanmoto's OpenAPI and documentation checks
passed. The Nagare 0.29.0 render validated the disabled and enabled
configurations, the policy-reader binding and redacted failures. The
implementation was exercised with disposable services. Production rollout
requires the Kansoku v2 catalog and the Hanmoto migration before enabling
the new gateway exporter.

## Context and Orientation

`hanmoto-server/src/Hanmoto/Server/Management.hs` constructs `PublicationDetail` and enforces En permissions. En is the service that decides what a caller can do on a publication. `hanmoto-core/src/Hanmoto/Publication/Activity.hs` persists manager-visible history. [ADR 005](../adr/005-gate-management-on-publication-authority.md) requires fresh mutation authorization. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) distinguishes inherited administrative actions. [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md) ties each history row to its originating change in one database transaction.

The content gateway serves an isolated revision using a signed grant. In `hanmoto-server/gateway/Hanmoto/Gateway.hs`, the optional observer receives an `ArtifactView` with publication, concrete revision and completion time only after a successful entry delivery. In `hanmoto-server/gateway/Hanmoto/Gateway/Kansoku.hs`, a bounded queue feeds a background sender. Its `encodeView` puts the grant-free URL in the event and in `properties.url`. [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) defines a completed view. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) limits gateway credentials. The release fixture in `tests/acceptance/artifact-analytics.py` already checks member and guest deliveries against real metrics grouped by route.

## Plan of Work

**Milestone 1 — Prove the event contract.** In `mori://shinzui/kansoku/packages/kansoku-api`, extend the `Kansoku.Event.Registry` entry for `page_view` with version 2 and a changelog note. Carry forward the required string URL and add optional string properties named exactly `publication` and `revision`. Keep version 1 available to explicit v1 and versionless producers. Regenerate the published catalog and confirm both versions appear at `GET /v1/schemas`. Kansoku permits grouping on scalar properties introduced in later versions. Historical rows without these properties can return a null group (see `mori://shinzui/kansoku/okf/adrs/concepts/ADR-4`).

In Hanmoto’s `encodeView`, set `schemaVersion` to 2 and serialize both verified IDs as strings alongside `properties.url`. Extend `hanmoto-server/test/KansokuTest.hs` to inspect the entire outgoing JSON, including both URLs, and confirm retries preserve the event ID and body. Before expanding the fixture, ingest one such event in a disposable Kansoku account, wait for its writer, and group the page-views metric by each property with an equality filter on publication. Acceptance requires the actual IDs in the result. Coordinate the catalog rollout before enabling the new producer.

**Milestone 2 — Make the setting an audited management operation.** Add `analyticsEnabled` to the detail type in `hanmoto-api/src/Hanmoto/Api/Publication.hs` and define `PUT /v1/publications/{publication}/analytics` with a boolean `analyticsEnabled` body. Return HTTP 200 with the boolean recorded for that operation, for example `{"analyticsEnabled":false}`. GET detail reports the current publication preference independently of the deployment export switch. Follow the existing authenticated command and idempotency-key convention. In `hanmoto-server/src/Hanmoto/Server/Management.hs` require fresh `manage`, retain the verified actor and administrative marker, and use the same lifecycle restrictions and publication serialization as metadata edits.

Add the next migration in `hanmoto-migrations/migrations/application/` for a per-publication preference and the time it most recently changed. Append the migration filename to `hanmoto-migrations/migrations/application/manifest`. Extend the SQL check constraint `publication_activity_kind` from `0014-project-associations.sql` with `analytics_changed`, preserving all existing kinds. An existing publication with no override reads as enabled with no transition cutoff. Check publication existence and erasure before applying that default. Commit a changed value, operation receipt and activity row together. Key the row to the source operation, expose the new value through the activity DTO and extend the activity kind filter and decoder.

Follow the operation identity in `hanmoto-core/src/Hanmoto/Publication/Store.hs` and [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md). Bind the receipt to publication, actor, key and request intent. Replaying a key with the same intent returns the original response. Conflicting intent under that key fails. A fresh key assigning the current value records a receipt while preserving the transition time and activity count. Serialize concurrent setters and erasure under the same publication lock. Extend the wire details in `hanmoto-api/src/Hanmoto/Api/Publication/Activity.hs` and exercise the filtered feed in `hanmoto-server/test/ManagementTest.hs`. Handle erasure under the existing publication lock and clear the setting with the other private projections.

**Milestone 3 — Enforce opt-out and verify delivery.** Give the background sender an internal policy lookup keyed by the publication ID from the verified grant. Implement it at the management service on a workload-authenticated interface at `GET /internal/publications/{publication}/analytics`. Return the preference and the cutoff needed to determine whether a delivery belongs to the current enabled interval. Authenticate before reading publication state. Return a missing-resource response for missing or erased publications. Set `Cache-Control: no-store`. Bind it to the configured management origin, authenticate the gateway using a dedicated scoped credential over TLS, and keep it off browser routes.

Configure the API-side verifier in `hanmoto-server/app/Standalone.hs` and the handler in `hanmoto-server/src/Hanmoto/Server/App.hs`. Bind a dedicated policy-reader secret to the API and gateway, keep the ingest key gateway-only, and exercise missing and invalid credentials at the real handler. Disable redirects on the credentialed client. Wire the lookup only on enabled exporters in `hanmoto-server/gateway-app/Main.hs`, `nagare/Config.hs` and the standalone fixture. The gateway needs neither a database credential nor an end-user token. Deny export on lookup error, missing publication, erasure or a disabled value.

After re-enabling, skip queued observations completed before the last enable transition. Use a conservative cutoff. Capture a gateway monotonic tick immediately before streaming the entry. Attach it to the observation only on successful completion, alongside the UTC completion time. Its age is an upper bound on the age of the completed view. Have management report the elapsed time since it confirmed the enable transaction committed, using a single database time base for confirmation and lookup across replicas. Until it can confirm the transition, suppress export. Persist the confirmation against that specific transition before acknowledging the enable command. The API retries pending confirmations under the publication lock when it starts and periodically while the policy reader is configured. At lookup response time, allow a post-transition view only if its monotonic age is strictly less than the reported enabled duration. This proves order even if the gateway and management UTC clocks have different offsets. Drop ambiguous boundary samples or invalid durations. Preserve UTC for the Kansoku payload and document clock stability and boundary drops in the operator guide.

Check before each send attempt, including retries, with bounded timeouts inside the existing delivery budget. A successful policy read authorizes one immediate attempt. A toggle can commit between that decision and the collector acknowledgement. A subsequent attempt always needs a fresh decision. Never place lookup or collector latency on the content response thread.

Extend the two-publication exercise in `tests/acceptance/artifact-analytics.py` and `tests/acceptance/artifact-analytics-browser.mjs`. Document API examples and rollout order in `docs/user/publication-api.md`, `docs/user/operate-standalone.md` and `docs/user/deploy-on-nagare.md`. Update the deployment render test for the policy-reader binding and redacted configuration errors. Document the new gateway-to-management dependency in ADR 008.

## Concrete Steps

For Milestone 1, locate the provider checkout with `mori registry show shinzui/kansoku --full`. From that repository root, run `nix develop -c just contracts` and `nix develop -c just contracts-check`. The regenerated catalog must include both page-view versions and the drift check must exit zero. Use the disposable account in the Hanmoto fixture for the ingest and query proof.

Run the following commands from the Hanmoto repository root. Enter the development shell, regenerate the API schema and run the management, gateway and deployment checks. For the final recipe, configure the disposable HTTPS collector and separate credentials described in the standalone runbook (`KANSOKU_URL`, `KANSOKU_WRITE_KEY`, `KANSOKU_SERVICE_TOKEN`).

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

For AC-1 and AC-4, read the default from an existing publication. As its owner switch it off and on with distinct operation keys. Read detail after each write and inspect the activity feed for exactly two changes with the verified actor and the corresponding values. Retry the first operation under its original key and confirm it returns the original off response while detail remains on. Reusing that key with the opposite value must conflict. A new key setting on again leaves the activity count and cutoff unchanged. Verify an inherited manager’s change carries the administrative marker and erasure removes private settings and change history. Use a live publication for the viewer denial case. Its write must return 403 and leave both state and activity untouched.

For AC-2, acquire a member grant and a guest link before opting publication A out. With deployment export enabled, use both to complete fresh network loads after opt-out, and read enabled publication B as a positive control. At the recording sender assert zero outgoing events for A, including after a policy timeout. Both readers must still receive the full entry. Re-enable A and demonstrate a fresh read counts. With deployment export disabled, exercise both settings and verify zero lookup and ingest attempts. Hold the first collector attempt at a retryable failure, switch off and on, then release the retry and assert the collector saw exactly one attempt. Also queue a completed read during the disabled interval and release it after re-enable. Use clocks with different UTC offsets, then count one later eligible read. Capture the signed content URL issued to each member and guest before opt-out and reuse each for the post-toggle network load. Opening a share link alone can issue a new grant.

For AC-3, use fresh IDs for each real run and isolate the account or filter to the test host and source service. Establish baseline counts before switching A off. Query `GET /metrics/page-views` with `groupBy=prop:publication`. Wait for the expected positive delta for B and assert A stays at its baseline. Inspect the actual collector requests after the controlled sender has processed the observations so that a delayed writer cannot hide an unwanted post. Apply `filter={"dimension":"prop:publication","op":"eq","value":"<B>"}` and `groupBy=prop:revision`. Compare the returned revision IDs and counts with completed reads. After re-enabling A and reading again, expect one group per enabled publication. Keep the existing URL and route assertions for older consumers.

## Idempotence and Recovery

Deploy the additive database schema and Kansoku catalog first. Bring up the internal lookup and upgraded exporters before exposing the manager toggle. For a first enablement, leave export off until every active gateway enforces the setting, then enable it once. If a deployment already exports, switch export off during a mixed-version rollout and before rolling back to an older gateway. Keep stored opt-outs through retries and rollbacks. Previously accepted events follow Kansoku’s retention rules. Use isolated credentials, fresh publications and bounded polling for repeatable acceptance.

## Interfaces and Dependencies

Hanmoto owns the publication setting, permission decision, activity and gateway payload. The deployment switch overrides every publication. Kansoku owns schema registration and property-based metric queries (`mori://shinzui/kansoku/apis/kansoku-api`). Use the separate metrics credential only from the acceptance harness. The originating console plan is `mori://shinzui/hanmoto-ui/plans/6-show-kansoku-view-analytics-for-publications`.

Revision 2026-12-01. Review corrected the provider schema rollout, specified receipt and activity storage behavior, and made the policy boundary testable across retries, previously issued grants and separate service clocks.
