---
id: 19
slug: observe-completed-artifact-entry-deliveries-at-the-content-gateway
title: "Observe completed artifact entry deliveries at the content gateway"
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
      at: 2026-11-29T21:13:23Z
      mode: "implement"
      note: "Implement and verify restricted entry completion observation."
---

# Observe completed artifact entry deliveries at the content gateway

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A Hanmoto deployment should be able to count a read wherever the reader came from. Introduce one observation at the point where the content gateway finishes serving the publication's HTML entry. A recording callback in the gateway suite will show exactly which reads qualify. Normal readers can continue opening the same links.

## Progress

- [x] 2026-11-29. The gateway reports one restricted observation after a completed member or guest entry GET, including a direct grant request, and its existing constructor still serves with collection disabled.
- [x] 2026-11-29. Failure, asset and cache tests establish the counting boundary. The existing browser isolation fixture passes against the changed gateway.

## Surprises & Discoveries

- Warp may buffer the final builder. The enabled entry path flushes before observation so a failed final write does not count.

## Decision Log

- 2026-11-28. Count each qualifying network response separately. The publication ID and the concrete revision ID suffice to group by artifact later. Neither the grant nor its subject belongs in the observation.

## Outcomes & Retrospective

The gateway suite passed its recording, interrupted-body and response-equivalence checks. The Playwright isolation recipe passed all three cases with the same fixture. [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) records the delivery boundary.

## Context and Orientation

An artifact is a publication with immutable revisions. Each revision's manifest names the HTML entry and the files it may load. The member viewer in `hanmoto-server/src/Hanmoto/Server/Viewer.hs` and the guest shell in `hanmoto-server/src/Hanmoto/Server/GuestShell.hs` obtain grants, signed proofs allowing a request to one publication origin and revision. The gateway in `hanmoto-server/gateway/Hanmoto/Gateway.hs` verifies the grant, looks up the manifest and redirects the grant root to its entry. In `serveFile`, `isEntry` checks the manifest path and media type. A GET streams stored bytes and appends Hanmoto's selection bridge at end of input. HEAD has its own response branch. An empty chunk signals end of input in `hanmoto-core/storage/Hanmoto/Publication/Storage.hs`.

[ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) owns signed paths, cache freshness, sandbox headers and bridge injection. [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) resolves guest access to the same grant boundary. [ADR 014](../adr/014-keep-member-credentials-behind-the-viewer-origin.md) keeps the reader credential on the viewer host. [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md) ties activity to durable management facts. Record the delivery rule in the gateway ADR or a linked local decision when implemented.

## Plan of Work

**Milestone 1. Observe the entry.** In the content-gateway library add a restricted `ArtifactView` carrying only `PublicationId`, `RevisionId` and a UTC observation time. Provide an observer-enabled gateway constructor alongside the existing `mkGateway`; route both through one implementation. Make disabled collection skip observer work. In the streaming GET branch use the verified claims and the manifest's entry test. Observe once after consuming the expected number of authored bytes and successfully writing the final bridge chunk. Use the injected clock for completion time. An early EOF, storage exception or failed send must leave the count at zero. Preserve streaming and the existing error behavior. A failure in analytics must never turn a successful read into a failed one. Keep asynchronous cancellation working.

Extend `hanmoto-server/test/GatewayTest.hs` with a recording callback and the existing signed multi-file fixture. Fetch the grant root, follow its redirect and fetch relative assets. Inspect the callback after consuming the body. Repeat with a separately minted guest grant and a direct entry GET. Each completed entry contributes exactly one observation with the expected publication and revision. A separate reload that reaches the gateway contributes another. Align tests with the existing cache policy, including a manifest-cache hit that still streams an entry.

**Milestone 2. Establish exclusions and isolation.** Exercise HEAD, a valid non-entry file (including secondary HTML if present in the manifest), unknown paths, an expired grant, wrong host, missing/withdrawn manifest after freshness elapses, and an interrupted body after headers. Use a controlled storage reader or streaming consumer to force truncation or failure and verify the callback did not run. Compare the disabled, recording and synchronously failing observer cases for the same good request. Reuse the existing real-browser test for the opaque iframe and relative assets. A read satisfied entirely from browser cache makes no gateway request. Keep cache headers intact.

## Concrete Steps

From the Hanmoto repository root in the project development shell, establish the baseline before editing. Run both checks again after the milestones.

```bash
just gateway-test
just browser-isolation-test
```

The first recipe runs the Cabal gateway suite. Its added tests should show one observed entry and zero for each excluded request. The second runs the Playwright fixture with browser checks enabled and should exit successfully.

## Validation and Acceptance

Assert the recording callback's exact list and order on sequential fixture reads. Fetch two different revisions of the same publication and confirm that the observation records the served revision on both. Confirm an entry still returns the original bytes plus the existing bridge, with the same headers and length. Compare against the disabled constructor. A valid grant that is only issued, a redirect without a follow-up entry GET, and a failed attempt each yield zero. There are no analytics browser requests, changes to author digests, or writes to the publication store.

## Idempotence and Recovery

The tests use temporary fixture storage and a fresh recording callback. They can run repeatedly. The original constructor keeps all production callers disabled until an exporter is supplied. The observable unit is a completed stream as seen by the server. A client could disconnect after the transport accepted the final write, so this cannot prove that a person saw the page.

## Interfaces and Dependencies

This work has no prerequisite child plan or Kansoku service dependency. Expose an `ArtifactView -> IO ()` observer to the caller in `Hanmoto.Gateway`. Its production implementation must return promptly and perform no network I/O on the response thread. The exported value and constructor will be consumed by [docs/plans/20-export-artifact-views-to-kansoku-from-an-opt-in-gateway.md](20-export-artifact-views-to-kansoku-from-an-opt-in-gateway.md). The observer receives no WAI request, raw path, grant claims object, subject or authored content.
