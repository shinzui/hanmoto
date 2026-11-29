---
id: 20
slug: export-artifact-views-to-kansoku-from-an-opt-in-gateway
title: "Export artifact views to Kansoku from an opt-in gateway"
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
      at: 2026-11-29T21:21:03Z
      mode: "implement"
      note: "Implement and verify opt-in Kansoku page-view export."
---

# Export artifact views to Kansoku from an opt-in gateway

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

An operator of the standalone Hanmoto gateway can enable artifact analytics with a Kansoku endpoint, a write key and the canonical viewer origin. Serving a revision then produces one queryable page view using its grant-free viewer link. A slow or unavailable collector cannot hold up a read.

## Progress

- [x] 2026-11-29. One real gateway entry reaches a disposable Kansoku account and can be found by its pinned route. The disabled and partially configured cases pass executable configuration checks.
- [x] 2026-11-29. Delivery remains bounded under timeout, throttling, invalid credentials and saturation. A retry preserves the original event and a second delivery gets its own event ID.

## Surprises & Discoveries

- A TLS fixture with an IP-only certificate name passed curl but failed the gateway client. The disposable acceptance endpoint now uses a DNS name and an explicit process-local CA bundle. See [FRIC-23](../friction-log/23-disposable-https-fixture-needs-a-dns-certificate-name.md).

## Decision Log

- 2026-11-28. Reuse Kansoku's declared page-view schema and route dimension. Restrict the producer to one write key and use a separate service token only for the operator's query.
- 2026-11-28. Assemble analytics URLs from a configured origin and validated identities. Request paths on the content gateway contain a signed bearer grant.

## Outcomes & Retrospective

The standalone gateway sent one entry delivery over trusted HTTPS to a disposable Kansoku with PostgreSQL and ClickHouse. A separate service token queried HTTP 200 and found value one for the fixture pinned route. The executable accepted the disabled and complete configurations and rejected every incomplete combination and invalid test setting without printing the supplied write key. With collection disabled, the same artifact read successfully and the collector received zero attempts.

The gateway suite passed the recording endpoint checks for exact event fields and headers, immutable retries, timeouts, throttling, terminal failures, queue saturation and discard on shutdown. [FRIC-23](../friction-log/23-disposable-https-fixture-needs-a-dns-certificate-name.md) was accepted with a DNS-named certificate and process-local trust for the fixture. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) records the opt-in exporter boundary.

## Context and Orientation

Start once [docs/plans/19-observe-completed-artifact-entry-deliveries-at-the-content-gateway.md](19-observe-completed-artifact-entry-deliveries-at-the-content-gateway.md) is Complete. It provides a callback with only publication ID, concrete revision ID and completion time for each successful entry GET. The ordinary constructor disables observation. `hanmoto-server/gateway-app/Main.hs` reads Settei configuration, creates read-only storage and verification keys, constructs the gateway and runs Warp. `hanmoto-server/hanmoto-server.cabal` keeps the content gateway and the management service in separate components. The pinned route format comes from `viewerUrlFor` in `hanmoto-server/src/Hanmoto/Server/Management.hs`. Use its route format without importing the management service into the gateway.

[ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) and [ADR 014](../adr/014-keep-member-credentials-behind-the-viewer-origin.md) define the grant and browser credential boundaries. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) keeps the gateway free of application secrets and database credentials. Record the optional, separately provisioned write-only credential and failure isolation in that decision or a linked ADR. Existing Kansoku contracts cover ingest identity and account scoping in `mori://shinzui/kansoku/okf/adrs/concepts/ADR-1` and `mori://shinzui/kansoku/okf/adrs/concepts/ADR-3`. Queryable dimensions and canonical counts are covered by `mori://shinzui/kansoku/okf/adrs/concepts/ADR-4`.

## Plan of Work

**Milestone 1. Prove one event.** Extend the gateway's Settei bindings with the three inputs below. Absence of all three selects the existing gateway with no queue, worker, DNS lookup or network dependency. Require a complete valid set when any is supplied. Use HTTPS origins with no user info, path, query or fragment. Mark the write key secret and accept the ingest-only key kind. Validate in both normal startup and the executable's configuration check, without contacting Kansoku in either path. Do not derive the viewer origin from the request Host or assume the first configured shell is the member viewer.

Build one small adapter in the gateway component using the existing project's HTTP and JSON facilities. It owns a bounded queue and one background sender supervised for the lifetime of Warp. The response thread only offers an observation without waiting for capacity. Send a single JSON event to `POST /v1/events`. Set the configured write key in a Bearer header, disable redirects, set finite connect/response timeouts, send JSON and accept both JSON success and problem responses. Allocate a fresh event ID per observation and retain the encoded event for its attempts. Send exactly these event fields (example identifiers are abbreviated here).

```json
{
  "eventId": "8678dbfe-e66d-4896-9b25-dcfbde3b2444",
  "eventName": "page_view",
  "schemaVersion": 1,
  "source": "service",
  "sourceService": "hanmoto",
  "occurredAt": "2026-11-28T12:00:00Z",
  "receivedAt": "2026-11-28T12:00:00Z",
  "url": "https://viewer.example.test/publications/pub_EXAMPLE/revisions/rev_EXAMPLE",
  "properties": {"url": "https://viewer.example.test/publications/pub_EXAMPLE/revisions/rev_EXAMPLE"},
  "context": {}
}
```

Use the observation time for both required timestamps. Kansoku replaces receipt time on ingest. Construct both URLs from the same value using the verified IDs. Use a sender-owned user agent and headers. Exclude inbound headers, IP address, title, filenames, share and member identity, referrer and query data. Validate a matching HTTP 202 single-event acknowledgement. For malformed acknowledgements, record a bounded delivery failure. Before expanding failure coverage, exercise one fixture GET through this adapter into a disposable Kansoku instance and poll the page-views metric with a separate account-matched service token for one row at its pinned route. Reuse this evidence for the downstream deployment exercise.

**Milestone 2. Bound delivery and loss.** Keep queue capacity, request deadline, maximum attempts and maximum event age finite and name their defaults in the operator guide. On capacity exhaustion, drop the new observation immediately. On an uncertain network result or retryable Kansoku throttling/unavailability, retry the identical payload with bounded backoff. Respect a 429 Retry-After, dropping when its wait exceeds the remaining budget. Treat authentication and permanent validation errors as terminal for the event. Bound response body reads. Use a finite shutdown drain or explicit discard. Track accepted, dropped and failed deliveries with bounded, rate-limited diagnostics free of payloads, credentials, IDs and remote error bodies. Keep reader availability and readiness independent of the exporter.

## Concrete Steps

From the Hanmoto repository root, in the project development shell, build the normal executable and run the gateway suite. Add the adapter tests to this suite or update this command to include the adapter's test component.

```bash
cabal build exe:hanmoto-gateway
just gateway-test
```

Resolve the provider-owned ingest and query examples before the real check. Use its development setup with isolated stores and a disposable account. Configure the gateway with a trusted TLS endpoint for that instance.

```bash
mori path mori://shinzui/kansoku/okf/guides/concepts/DOC-11
mori path mori://shinzui/kansoku/okf/guides/concepts/DOC-10
```

After one fixture entry GET, query from an operator shell using the separate service token. Set FROM and TO to UTC dates covering this run. Include the configured viewer host if the account serves several deployments.

```bash
curl --fail --silent --show-error --get "$KANSOKU_URL/metrics/page-views" \
  -H "Authorization: Bearer $KANSOKU_SERVICE_TOKEN" \
  --data-urlencode "from=$FROM" --data-urlencode "to=$TO" \
  --data-urlencode 'filter=source_service:eq:hanmoto' --data-urlencode 'groupBy=route'
```

## Validation and Acceptance

A recording HTTP server must see the exact allowlisted JSON keys and only the configured ingest credential. Assert byte-identical bodies on retry after a lost response and distinct IDs on two qualifying GETs. Hold the sender in a controlled stall, fill the queue, and show that a further entry and an asset finish successfully before the stall is released. Test 429 with Retry-After, retryable 503, 400 conflict, revoked key, malformed acknowledgement and shutdown. Capture diagnostics with sentinel secrets, subjects and paths and assert none appear. In the disabled case assert zero connection attempts. The real query must return HTTP 200 and a point with the expected pinned route and value one in the isolated account.

## Idempotence and Recovery

A retry uses the same event ID, body and timestamps so Kansoku's acceptance ledger counts it once. Backlog can be lost on process termination or sustained outage. Remove the three settings and restart to disable collection. Fix credentials or endpoint and restart to resume future views. Published revisions need no migration or replay.

## Interfaces and Dependencies

The proposed process inputs are `HANMOTO_KANSOKU_URL` (collector origin), `HANMOTO_KANSOKU_WRITE_KEY` (secret) and `HANMOTO_KANSOKU_VIEWER_ORIGIN` (trusted canonical viewer origin). [docs/plans/21-configure-artifact-analytics-and-verify-counts-in-kansoku.md](21-configure-artifact-analytics-and-verify-counts-in-kansoku.md) consumes those names and the page-view wire contract. The HTTP contract belongs to `mori://shinzui/kansoku/packages/kansoku-api`. No provider schema change is required. Use Mori to inspect any library newly added to a component and verify registry and upstream releases before changing package bounds.
