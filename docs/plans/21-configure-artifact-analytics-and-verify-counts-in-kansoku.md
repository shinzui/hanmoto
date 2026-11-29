---
id: 21
slug: configure-artifact-analytics-and-verify-counts-in-kansoku
title: "Configure artifact analytics and verify counts in Kansoku"
kind: exec-plan
created_at: 2026-11-28T20:40:23Z
intention: "intention_01m8hy4bgce9095213a926xrva"
master_plan: "docs/masterplans/4-add-optional-kansoku-analytics-for-hanmoto-artifact-views.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-28T20:40:23Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-29T21:31:40Z
      mode: "implement"
      note: "Render the dedicated gateway Secret and verify real member and guest analytics."
---

# Configure artifact analytics and verify counts in Kansoku

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

An operator can turn on artifact analytics once for a deployed Hanmoto gateway and see both member and guest deliveries in Kansoku. The same deployment definition must also work without a Kansoku account. Demonstrate the switch with artifacts published before it was enabled and report the counts by publication and revision.

## Progress

- [x] 2026-11-29. Disabled and enabled deployment renders pass executable configuration checks. Only the opted-in gateway receives the dedicated analytics write key.
- [x] 2026-11-29. A disposable deployment proves counts for current, pinned and guest links, successful reads during a collector outage, and a return to disabled operation. The operator guide reproduces the query.

## Surprises & Discoveries

- Settei diagnostics can show a rejected public value. Validate Kansoku origins before rendering diagnostics so an invalid origin with embedded user information is rejected without echoing it. The deployment render regression test verifies that boundary.
- The earlier pinned fixture revision needs a label to stay readable by the ordinary viewer after another revision becomes current. The fixture now establishes that label through the normal API before enabling analytics.

## Decision Log

- 2026-11-28. Use a dedicated secret reference on the gateway worker. Giving the gateway the application's managed environment would also expose unrelated authority.
- 2026-11-28. Read analytics with an operator's Kansoku credential. Hanmoto publication management permissions and activity feeds are separate from access to account-wide analytics.

## Outcomes & Retrospective

`just deployment-render-test` passed with Nagare 0.29.0. The gateway receives one dedicated runtime Secret reference and the two public origins. The API and migration settings are identical in both renders. The executable refused partial and invalid settings with redacted output.

`just artifact-analytics-test` completed with Chromium, real Shomei and En, the Hanmoto executables, and real Kansoku backed by disposable PostgreSQL and ClickHouse. Current, earlier pinned, and separate artifact routes returned 2, 1, and 1 views. Their publication totals were 3 and 1. Asset, HEAD, denied and grant-only operations made zero ingest attempts. The write key could not query, and the enabled browser response matched the disabled entry bytes and isolation headers. Blocking the collector and restarting disabled both preserved access and kept the totals stable. Stored manifests and blobs were identical across the switch.

`just docs-check` passed. The standalone runbook covers the credentials, delivery and retention semantics, test setup, and operator query. The Nagare runbook and [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) record the dedicated gateway credential boundary.

## Context and Orientation

Start once [docs/plans/20-export-artifact-views-to-kansoku-from-an-opt-in-gateway.md](20-export-artifact-views-to-kansoku-from-an-opt-in-gateway.md) is Complete. It supplies a gateway executable with three optional inputs. `HANMOTO_KANSOKU_URL` selects the collector HTTPS origin, `HANMOTO_KANSOKU_WRITE_KEY` authenticates ingest, and `HANMOTO_KANSOKU_VIEWER_ORIGIN` names the canonical HTTPS viewer. Supplying all three enables reporting. Their absence disables it. A successful entry GET produces a `page_view` v1, with source service `hanmoto` and the grant-free route `/publications/<pub-id>/revisions/<rev-id>`. The gateway sends no reader identity.

`nagare/Config.hs` builds the API service, content gateway worker and release migration task. It already computes the viewer origin, sets the worker to `NoManagedEnv`, and uses `EnvSecretRef` for a specific runtime credential elsewhere. `tests/deployment/render.py` renders this definition and checks executable configuration against the result. `tests/acceptance/member-workflows.py` drives ordinary signed-in and guest journeys. `docs/user/deploy-on-nagare.md` and `docs/user/operate-standalone.md` are the operator entry points.

[ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) and [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) explain why member, direct and guest reads reach the same gateway. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) isolates workload authority. [ADR 014](../adr/014-keep-member-credentials-behind-the-viewer-origin.md) confines browser credentials to their owner. The provider enforces account-scoped keys and query access under `mori://shinzui/kansoku/okf/adrs/concepts/ADR-3` and defines canonical page-view counts under `mori://shinzui/kansoku/okf/adrs/concepts/ADR-4`.

## Plan of Work

**Milestone 1. Render the switch.** Add optional deployment inputs for collector origin and the name of an independently provisioned Secret. The Secret must have an entry named `HANMOTO_KANSOKU_WRITE_KEY`. Select an ingest-only key from the intended account. Let the configuration builder reject a partial opt-in and derive the canonical viewer origin from its existing viewer-host setting. In enabled mode add the two public origins and one explicit runtime Secret reference to the worker. Keep its managed environment disabled and its bucket and key-set bindings read-only and verify-only. Provision the dedicated Secret separately from the application's shared runtime Secret so the API cannot inherit the key. Do not put the key in image arguments, literal environment maps or render artifacts. The service-token credential used to query Kansoku belongs exclusively to the operator.

Extend the disabled render assertions and add a second render with the integration enabled. Assert reference name and key, exact public settings, and absence of analytics credentials on the API and migration workloads. Run the gateway configuration check with placeholder secret values supplied only to the test process. Verify partial or invalid settings fail with redacted diagnostics. Update the deployment ADR to match the credential boundary actually verified.

**Milestone 2. Prove counts through the reading paths.** Add a reproducible acceptance recipe, proposed name `artifact-analytics-test`, using the local acceptance fixture, a real Kansoku ingest and writer, and a separate matching metrics credential. Let the harness use a trusted test HTTPS endpoint and a dedicated account. Document the environment variables and prerequisites, isolate each run with newly created publications and give asynchronous metric polling a finite deadline. Reuse the normal viewer and guest workflows and the real gateway. Ensure fixture recorders, browser transcripts and failures redact `/~g/` and guest bearer paths.

Publish two revisions of one fixture while analytics is disabled, keeping the first addressable. Also publish a second artifact to prove that routes do not collide. Start with fresh browser contexts or make explicit network GETs to eliminate browser-cache ambiguity. Open the first publication's current link as a member, its earlier pinned revision as a member, and its follow-current guest share once each. Open the second publication once. Observe entry responses to ensure each journey makes exactly one qualifying GET even if the browser also loads assets. Expect two views on the first publication's current revision, one on its older revision, and one on the other publication. Sum the points belonging to each publication across the selected buckets to recover totals of three and one. Issuing unused grants, opening a redirect without following it, fetching assets and an expired or denied request must add zero.

Complete the recipe with a blocked collector, confirm the reader still receives the artifact, then disable export and restart. Verify a subsequent qualifying read produces zero outbound attempts. Allow already accepted events to settle before comparing totals. Keep credential management and acceptance against an isolated environment, without changing a live Labs deployment.

## Concrete Steps

From the Hanmoto root, run the existing render check, the new acceptance recipe, and the documentation bundle check. If editing a profiled guide, maintain its timestamp and bundle log per repository convention.

```bash
just deployment-render-test
just artifact-analytics-test
just docs-check
```

The acceptance recipe must fail clearly if its required account, provider or fixture inputs are unavailable. In the operator guide show how to provision distinct ingest and query credentials, turn the switch on and off, interpret dropped events, and run this query. Set FROM and TO to UTC dates bracketing the fixture reads, and VIEWER_HOST to the host represented by the canonical viewer URL.

```bash
curl --fail --silent --show-error --get "$KANSOKU_URL/metrics/page-views" \
  -H "Authorization: Bearer $KANSOKU_SERVICE_TOKEN" \
  --data-urlencode "from=$FROM" --data-urlencode "to=$TO" \
  --data-urlencode 'filter=source_service:eq:hanmoto' \
  --data-urlencode "filter=host:eq:$VIEWER_HOST" \
  --data-urlencode 'groupBy=route' --data-urlencode 'timeGrain=day'
```

The response should contain `metric=page_views` and points with numeric `value` and a pinned viewer path under `group.route`. Include the expected fixture rows and show how to sum exact publication path segments rather than matching arbitrary substrings. The provider documents the query and ingest contracts at `mori://shinzui/kansoku/okf/guides/concepts/DOC-10` and `mori://shinzui/kansoku/okf/guides/concepts/DOC-11`.

## Validation and Acceptance

The default render works with no Secret, credentials or collector. In the enabled render the gateway gets one dedicated write-key reference and no database or signing authority. The real query returns the three expected revision groups and their counts for these fixture IDs. A write key cannot read these metrics. Browser network traces show only the normal viewer, guest and content flows, and authored HTML, manifests and public browser policy are identical across the switch. The guide explains that browser-cache-only visits, interrupted deliveries and dropped observations during outages cannot be recovered as views. A completed delivery supplies neither unique-person counts nor reading duration.

## Idempotence and Recovery

Use fresh fixture IDs and restrict assertions to their exact routes so that rerunning a test cannot mix old reads into its expected totals. Restore the disabled render and restart the worker to stop new exports. Revoke the dedicated write key when retiring the integration. Previously accepted Kansoku data follows that account's retention settings. Hanmoto withdrawal and erasure do not themselves delete aggregate analytics held by another service. Document this for operators before enablement.

## Interfaces and Dependencies

The input triplet, `sourceService=hanmoto` and the pinned URL contract belong to the gateway exporter. This plan owns only the Nagare mapping, operator-facing instructions and end-to-end exercise. Use `mori://shinzui/nagare/docs/user-manual` for workload environment and Secret-reference semantics. The analytics account controls who can see its counts and publication and revision identifiers. Keep query credentials outside all Hanmoto workloads.
