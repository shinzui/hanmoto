---
id: 5
slug: publish-to-multiple-hanmoto-servers-with-personal-sign-in
title: "Publish to multiple Hanmoto servers with personal sign-in"
kind: master-plan
created_at: 2026-12-04T21:14:46Z
intention: "intention_01m91e15p6ezz905efvxesshe7"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-12-04T21:14:46Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-04T21:33:45Z
      mode: "implement"
      note: "Implement named deployment selection and investigate the member viewer regression"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-09T14:09:48Z
      mode: "implement"
      note: "Close the ordinary-creator Labs integration gate and reconcile the published plan status."
---

# Publish to multiple Hanmoto servers with personal sign-in

This MasterPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.


## Vision & Scope

One installed CLI can publish the same source document to several independently operated Hanmoto deployments. Each operator supplies a management endpoint and, for browser login, a Shomei issuer, public client ID and exact registered loopback callback. An engineer keeps those records under names of their choice in a personal config. With a default selected, `hanmoto publish report.html` is enough. To override the destination for one invocation:

```bash
hanmoto --server staging publish report.html
hanmoto --server production publish report.html
```

The first interactive publish opens the system browser for the selected deployment. Later publishes can use its saved login. A repository can record distinct publication IDs and revision preconditions for each destination. The release criterion is a second, ordinary user reading the actual uploaded document via the emitted link. Labs is one pilot; a separately configured non-Labs deployment exercises the same released interface.


## Decomposition Strategy

Define the target once because identity, credentials and revision history all depend on it. Then build native personal sign-in and retryable repository publishing as independent consumers. Investigate the reader failure immediately using today's publisher. The final rollout joins all four behaviors. Configuration follows Haskell Jitsurei's pointer to the Settei CLI standard. The configuration child owns single-format YAML, the standard layers, and diagnostics. [Haskell CLI overview](mori://shinzui/haskell-jitsurei/docs/cli-overview) · [Settei CLI standard](mori://shinzui/keiro-runtime-patterns/docs/config-settei-cli-standard)

Keep existing architectural contracts: the server authorizes each action, committed revisions have repeatable receipts, browser member credentials stay on the viewer origin and the content host serves authorized revisions in isolation. A native client gets its own interactive Shomei session. [Authority](../adr/005-gate-management-on-publication-authority.md) · [Receipts](../adr/003-commit-revision-facts-and-receipts-together.md) · [Member credentials](../adr/014-keep-member-credentials-behind-the-viewer-origin.md) · [Content isolation](../adr/006-bind-view-grants-to-isolated-origins.md) · [Interactive sessions](mori://shinzui/shomei/okf/adrs/concepts/ADR-1)


## Exec-Plan Registry

| # | Title | Path | Hard Deps | Soft Deps | Status | Deliverable |
|---|---|---|---|---|---|---|
| 25 | Named server configuration | [Plan 25](../plans/25-configure-named-hanmoto-servers-with-settei.md) | None | None | Complete | Select, explain and validate a deployment for all CLI requests. |
| 26 | Personal CLI sign-in | [Plan 26](../plans/26-sign-in-to-a-selected-hanmoto-server-from-the-cli.md) | EP-25 | None | Complete | Publish using the selected server's login and renew the session. |
| 27 | Repository publications | [Plan 27](../plans/27-track-repository-publications-across-hanmoto-servers.md) | EP-25 | None | Complete | Update one document on either of two servers without confusing revisions. |
| 28 | Reader verification and rollout | [Plan 28](../plans/28-verify-published-links-with-ordinary-readers-across-deployments.md) | EP-25, EP-26, EP-27 | None | Complete | Verify the emitted link as a reader and publish the operator and engineer guides. |

Plan 28 M1 has no hard dependencies. The listed dependencies apply to M2.


## Dependency Graph

Start 25 and 28 M1 independently. Once 25 is accepted, 26 and 27 can proceed independently. Plan 27 can use an explicitly selected token file and existing authenticated API to verify binding and retry semantics. Plan 26 owns the first real browser-to-CLI-to-server publish before expanding keyring variants. Plan 28 M2 exercises both consumers of 25's resolved target using one packaged binary.


## Integration Points

**Server selection.** Plan 25 owns the public options, file format and typed resolved target. A deployment is identified by its normalized management base URL including any path prefix; aliases are local labels. Plan 26 additionally binds a login to issuer, client ID and subject. Plan 27 binds an input to endpoint, publication ID and expected current revision. Both consume the target selected by 25. Record this boundary in a local ADR during implementation once the two consumers have exercised it.

**Publication and links.** Plan 27 owns the local mapping and interrupted operation record. Plan 26 composes authentication with the existing publish operation, preserves JSON output and exposes current and pinned viewer links for the selected server. Plan 28 tests these links when the viewer origin differs from the management endpoint. The API remains responsible for permissions and preventing conflicting updates.

**Operator handoff.** Plan 26 owns the native-client registration contract. Plan 28 documents self-hosted setup, provisions the Labs pilot through [Labs infrastructure](mori://tan/tan-ng-labs) and verifies ordinary reader access. An operator can distribute a public profile without shipping a new Hanmoto binary.


## Progress

All four children and the integration gate are complete. The December 9
Labs pilot verified a personal publish and warm revision from an ordinary
creator on `hanmoto-00009`. A separate ordinary Viewer rendered the authored
HTML and stylesheet in Chromium and WebKit. Two disposable deployments
verified target and repository isolation.


## Surprises & Discoveries




## Decision Log

2026-12-04. The [original Labs ExecPlan](../plans/24-publish-html-to-labs-with-an-engineer-s-own-account.md) is superseded. Generalize the product interface to operator-defined server profiles while retaining the original personal-login, repeat-publishing and real-reader outcomes. Keep the existing Rei intention for continuity.

2026-12-04. Use one typed Settei resolution contract and test two endpoints even when they share an identity provider. A single successful Labs publish would not detect routing, credential or publication-state mixups.


## Outcomes & Retrospective

One CLI resolves an operator-defined deployment, verifies a personal login and
records the deployment's publication and current revision in Git. Retry tests
recovered the original operation across restarts and preserved the mapping on
a stale write. A Labs member with creator access used the packaged CLI to create
and update the same publication. The ordinary Viewer read the current content
with a publication-specific grant and was denied after revocation. The viewer's
exact Origin check and content isolation remained in effect.
[Acceptance](../acceptance/2026-12-04-multi-server-publishing.md#labs-ordinary-creator-acceptance-2026-12-09)

[ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) records the
shared identity boundary. [ADR 014](../adr/014-keep-member-credentials-behind-the-viewer-origin.md)
records the browser request behavior.
