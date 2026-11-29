---
id: 4
slug: add-optional-kansoku-analytics-for-hanmoto-artifact-views
title: "Add optional Kansoku analytics for Hanmoto artifact views"
kind: master-plan
created_at: 2026-11-28T20:40:16Z
intention: "intention_01m8hy4bgce9095213a926xrva"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-28T20:40:16Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-29T21:11:12Z
      mode: "implement"
      note: "Coordinate gateway observation, exporter and deployment acceptance."
---

# Add optional Kansoku analytics for Hanmoto artifact views

This MasterPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.


## Vision & Scope

An operator can enable Kansoku once for a Hanmoto deployment and see how many times each publication revision was served, including revisions published before enablement. A member opening the current or pinned link, a guest redeeming a share, and a reader opening a valid grant directly all fetch the same manifest entry from the content gateway. Publication authors have nothing to install, edit or republish.

A view means one authorized HTML entry GET whose response body the gateway finished streaming. Another completed GET counts again. A browser cache hit that never reaches the gateway is invisible. Crawlers with valid access may count. This measures deliveries. Unique readers, time on page, interaction events, a Hanmoto dashboard and historical backfill are outside this plan. Operators read aggregate counts in the configured Kansoku account. Collection is off by default and best effort when enabled.

## Decomposition Strategy

The gateway already distinguishes the entry from assets and redirects. Establish that counting rule with a recording test first. The second child owns authenticated delivery to Kansoku, including bounded loss when the collector is slow. The third child owns the deployment switch and proves that two ordinary reading paths appear in a real query. Instrumenting the member shell alone would miss direct loads. Counting grant issuance would include links nobody opened.

[ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) defines the content gateway and cache boundary. [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) explains how guest shares converge on a revision grant. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) gives the gateway least privilege. [ADR 014](../adr/014-keep-member-credentials-behind-the-viewer-origin.md) keeps member credentials on the viewer origin. [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md) defines a separate, erasable management feed. Reading an artifact will create no publication activity or lifecycle fact.

Kansoku already accepts authenticated, retry-safe events, scopes writes and queries to an account, and groups canonical page views by URL path. Its page-view schema supplies the reporting dimension we need. The source contracts are `mori://shinzui/kansoku/okf/adrs/concepts/ADR-1`, `mori://shinzui/kansoku/okf/adrs/concepts/ADR-3`, `mori://shinzui/kansoku/okf/adrs/concepts/ADR-4`, `mori://shinzui/kansoku/okf/guides/concepts/DOC-11` and `mori://shinzui/kansoku/okf/guides/concepts/DOC-10`.

## Exec-Plan Registry

| # | Title | Path | Hard Deps | Soft Deps | Status |
|---|-------|------|-----------|-----------|--------|
| 19 | Observe completed artifact entry deliveries at the content gateway | [docs/plans/19-observe-completed-artifact-entry-deliveries-at-the-content-gateway.md](../plans/19-observe-completed-artifact-entry-deliveries-at-the-content-gateway.md) | None | None | Complete |
| 20 | Export artifact views to Kansoku from an opt-in gateway | [docs/plans/20-export-artifact-views-to-kansoku-from-an-opt-in-gateway.md](../plans/20-export-artifact-views-to-kansoku-from-an-opt-in-gateway.md) | EP-19 | None | Complete |
| 21 | Configure artifact analytics and verify counts in Kansoku | [docs/plans/21-configure-artifact-analytics-and-verify-counts-in-kansoku.md](../plans/21-configure-artifact-analytics-and-verify-counts-in-kansoku.md) | EP-20 | None | Complete |

## Dependency Graph

Complete 19 before 20 so the exporter can consume a tested stream-completion callback. Complete 20 before 21 so the deployment renderer and reporting exercise target a working executable and its validated settings. The first real Kansoku check occurs in 20 with one emitted event. The cross-plan acceptance gate in 21 expands this to current, pinned and guest reading paths.

## Integration Points

- **Gateway observation.** Plan 19 owns the restricted value (publication ID, concrete revision ID, time) and the optional callback alongside `mkGateway` in `hanmoto-server/gateway/Hanmoto/Gateway.hs`. Existing callers keep a disabled default. Plan 20 supplies a nonblocking queue offer to that callback and composes its lifetime in `hanmoto-server/gateway-app/Main.hs`. Plan 19 owns counting tests. Plan 20 owns adapter tests and Cabal dependencies for transport.
- **Wire and reporting contract.** Plan 20 owns one immutable Kansoku `page_view` v1 per admitted delivery, with `source=service`, `sourceService=hanmoto`, and a grant-free, pinned viewer URL in both URL fields. Plan 21 reads page-view totals grouped by `route`, filtered by source service and viewer host. Summing revision routes for the same publication gives the artifact total.
- **Deployment contract.** Plan 20 defines the gateway inputs `HANMOTO_KANSOKU_URL`, `HANMOTO_KANSOKU_WRITE_KEY` and `HANMOTO_KANSOKU_VIEWER_ORIGIN`. All absent disables export. Plan 21 owns mapping these to the worker, including a dedicated ingest-only Secret reference, in `nagare/Config.hs` and `tests/deployment/render.py`. Keep the gateway's existing isolation from application-managed secrets, database, identity services and private signing keys. Record the narrow credential exception and the best-effort observation boundary in the local ADR corpus as they are implemented.

## Progress

All three child plans and the final integration gate are complete. The isolated deployment verified member and guest reads, both render modes, and continued operation during a collector outage and after disabling export.

## Surprises & Discoveries

## Decision Log

- 2026-11-28. Observe entry completion in the gateway. All supported readers converge there, the gateway knows the resolved revision, and uploaded bytes, manifests and browser policies can keep their present contracts.
- 2026-11-28. Use Kansoku's existing page-view metric with a reconstructed pinned URL and an ingest-only credential. This makes the counts immediately queryable with a separate operator credential and keeps bearer paths and reader identities out of analytics.
- 2026-11-28. Use a bounded in-memory exporter. Preserving the ability to read private artifacts during collector outages takes precedence over complete accounting across crashes or saturated queues.

## Outcomes & Retrospective

A deployment can enable best-effort artifact delivery counts using a dedicated Kansoku ingest key on the gateway. Publication authors and existing revisions need no changes. The disposable Kansoku query returned 2 views for the current revision, 1 for the earlier pinned revision, and 1 for the separate artifact. The corresponding publication totals were 3 and 1. The outage and disable checks preserved artifact reads and left those counts unchanged.

The gateway and browser isolation checks, both Nagare configuration renders, and documentation profile checks passed. [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) records the observation boundary. [ADR 008](../adr/008-consume-platform-buckets-and-rotating-key-sets.md) records the credential, failure isolation, and retention boundaries. The [standalone runbook](../user/operate-standalone.md#count-artifact-deliveries-in-kansoku) covers enabling, querying, and disabling the integration.
