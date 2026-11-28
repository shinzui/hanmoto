---
id: 3
slug: make-hanmoto-usable-for-labs-members
title: "Make Hanmoto usable for Labs members"
kind: master-plan
created_at: 2026-11-27T21:20:18Z
intention: "intention_01m8fe87rfejhvtr4m9bk1frsr"
provenance:
  created_by:
    model: "gpt-6.2-sol"
    harness: "codex-cli"
    at: 2026-11-27T21:20:18Z
  revisions:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-11-27T22:09:25Z
      mode: "update"
      note: "Aligned viewer acceptance gates and ownership across the four member journeys"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-28T05:26:51Z
      mode: "implement"
      note: "Started the member session and viewer dependency"
  reviews:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-11-27T22:09:25Z
      verdict: "approved"
      note: "Aligned viewer acceptance gates and ownership across the four member journeys"
---

# Make Hanmoto usable for Labs members

This MasterPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.

## Vision & Scope

A Labs member can open an existing publication link. If they already have a Labs session, the link opens without another prompt. Otherwise Labs asks them to sign in with their passkey and Hanmoto returns them to the same publication or pinned revision. A **Publications** entry in the Labs portal opens a catalog filtered by that member's access. A member with publishing permission can select an HTML file or a folder with its assets, publish it and copy a stable link. Authorized managers can share a member link or issue and revoke an external guest link. A guest opens that link without a Labs account.

The first release covers the standalone Hanmoto deployment in mori://tan/tan-ng-labs. Shomei supplies identity and the Hanmoto En tenant supplies publication authority. The CLI and machine bearer API remain supported. Fleet-wide administrator screens, Kikan's member shell, Mori association, and composing HTML in the browser are outside this initiative.

## Decomposition Strategy

Deliver signed-in links first. A recipient can use them independently of the catalog and upload flow. Browser publishing then provides the catalog and the full upload-to-link operation using the existing management API. Sharing builds on a minimal publication detail screen and can be tested with a seeded publication while upload work continues. Labs rollout owns configuration, access enrollment, portal discovery and proof with ordinary people. That work has a separate cross-repository boundary and a cloud runtime which the disposable stack cannot prove by itself.

The existing authority and isolation decisions shape this work. En remains authoritative per publication and action, while the gateway serves only a short-lived view grant at an isolated origin. The catalog intersects En results with database rows before exposing metadata. Browser upload can use the same-origin management proxy and reuse the existing limits and operation receipts. Guest links keep their current expiry and revocation behavior. [Publication authority](../adr/005-gate-management-on-publication-authority.md) · [Content isolation](../adr/006-bind-view-grants-to-isolated-origins.md) · [Guest redemption](../adr/007-record-share-lifecycle-and-bound-redemption.md) · [Browser HTTP boundary](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) · [Catalog](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)

Nagare exposes the Shomei authorization-code flow at the auth portal and reuses the browser's Labs session. The Labs portal already has regular-member navigation, while its generic site list reflects Nagare host grants. Hanmoto's portal entry should be an explicit navigation link. The app will decide individual publication access once the member opens it. The two platform ADRs were read locally. Their artifact-level URIs are pending in Mori. See mori://shinzui/nagare, project-relative `docs/adr/0040-the-auth-portal-origin-serves-shomei-s-oidc-endpoints-through-the-enforcer.md`, and mori://tan/tan-ng-labs, project-relative `docs/adr/0004-the-intranet-portal-is-a-backend-for-frontend-at-the-apex.md`. The portal rollout is indexed at mori://tan/tan-ng-labs/docs/package-and-deploy-the-portal-at-the-intranet-apex-behind-login.

## Exec-Plan Registry

| # | Title | Path | Hard Deps | Soft Deps | Status |
|---|---|---|---|---|---|
| 15 | Open Hanmoto publication links with Labs sign-in | [docs/plans/15-open-hanmoto-publication-links-with-labs-sign-in.md](../plans/15-open-hanmoto-publication-links-with-labs-sign-in.md) | None | None | Complete |
| 16 | Browse and publish Hanmoto revisions in the browser | [docs/plans/16-browse-and-publish-hanmoto-revisions-in-the-browser.md](../plans/16-browse-and-publish-hanmoto-revisions-in-the-browser.md) | EP-15 M1 to start, EP-15 M2 for integrated M2 acceptance | None | Complete |
| 17 | Share Hanmoto publications from the browser | [docs/plans/17-share-hanmoto-publications-from-the-browser.md](../plans/17-share-hanmoto-publications-from-the-browser.md) | EP-16 M1 to start, EP-15 M2 for member-link acceptance | None | Complete |
| 18 | Roll out the Hanmoto member experience on Labs | [docs/plans/18-roll-out-the-hanmoto-member-experience-on-labs.md](../plans/18-roll-out-the-hanmoto-member-experience-on-labs.md) | EP-15 M1 for rollout prep, EP-15 M2 for the reader pilot, EP-16 and EP-17 for member launch | None | In Progress |

## Dependency Graph

Begin with EP-15 M1. It delivers and proves the browser session, callback and cookie-authenticated API path against real disposable Shomei and En. Its accepted API mount lets EP-16 start and gives EP-18 the deployment settings needed for preparation. EP-15 M2 delivers the viewer and can proceed alongside EP-16 M1. The reader pilot begins once the viewer passes locally and the Labs API and schema have advanced to the required baseline.

EP-15 M2 is required to accept the open-link journeys in both EP-16 M2 and EP-17 M1. EP-17 can develop guest controls on seeded data while waiting. The reader pilot depends only on EP-15 and EP-18 preparation.

EP-16 M1 provides a signed-in catalog and a publication detail screen with a place to mount actions. EP-17 consumes that screen, so sharing and EP-16 M2 uploads can proceed concurrently. EP-18 can stage the portal link ahead of launch. It enables the entry for ordinary members once the reader pilot, full browser publishing and sharing have passed together on the candidate.

## Integration Points

| Shared artifact | Owner | Consumer and first proof |
|---|---|---|
| Viewer-host sign-in and browser API mount under `/app/api/v1` | EP-15 | EP-16 and EP-17 call the mount on the same origin. First proof exchanges a real authorization code and reads `/app/api/v1/session` as an ordinary person before implementing additional routes. The mount passes the person's Shomei authority through the existing management implementation. |
| Root catalog, publication detail, shared error handling and action placement | EP-16 | EP-15 supplies stable current and pinned viewer paths. EP-17 adds share controls on the detail screen. Verify entry from a catalog row and a successful publish result while preserving the same viewer URLs. |
| Member URLs and guest redemption | EP-15 for viewer paths, EP-17 for browser share workflows | EP-18 verifies an entitled reader and an unrelated person against the same member URL, then an external link in a clean browser context before and after revocation. |
| Nagare viewer, share and content hosts, En roles and portal entry | EP-18 owns rollout and portal configuration. EP-15 owns the app's OIDC configuration and session storage. | Tested configuration flows through the existing API service and release hook. Deploy the reader pilot before enabling portal discovery. Keep browser sessions scoped to the viewer host. |

EP-15 owns viewer-origin dispatch, the method/path allowlist and the disposable HTTPS sign-in fixture. EP-16 consumes EP-15’s detail read and adds catalog, labels, history and streaming publish operations to that mount. EP-17 adds share operations and uses the same origin checks. EP-16 owns the detail action area and its keyboard focus behavior. EP-17 owns the Share dialog and its copy feedback. EP-18 records the role on the specific pilot publication for each reader.

During implementation, record the browser session and bearer API boundary in an ADR and update the isolation ADR for the new member shell behavior. Record any durable topology or launch decisions revealed by the Labs pilot in the owning repository.

## Progress

EP-15, EP-16 and EP-17 are complete in the disposable stack. Live Labs was serving `7767575` at preflight. The reviewed En update has converged and matches the Hanmoto schema. A disposable upgrade from that running commit preserved an existing publication, current revision and native publishing. The portal entry is staged in mori://tan/tan-ng-labs and remains gated on pilot acceptance. [Labs release work](../plans/18-roll-out-the-hanmoto-member-experience-on-labs.md)

## Surprises & Discoveries

- The same viewer session worked across two API replicas and refreshed once for concurrent requests. The catalog and sharing can use the browser mount without a new credential boundary. [Browser session decision](../adr/014-keep-member-credentials-behind-the-viewer-origin.md)

## Decision Log

- 2026-11-27. Replace manual token entry in the Labs browser experience with a Hanmoto-owned sign-in session on the existing viewer host. Reuse the Labs Shomei issuer and keep person-level checks in En. A same-origin browser API mount lets the server hold credentials and reuse management handlers.
- 2026-11-27. Put the reader pilot ahead of portal discovery and rollout of publishing controls. Existing deep links provide the smallest independently demonstrable improvement, and their passkey roundtrip exercises the shared interface before upload and sharing depend on it.
- 2026-11-27. Give eligible people or teams ordinary En membership and explicit creator grants where needed. A portal link makes Hanmoto discoverable. Each publication still needs its own access decision, and an external guest link follows the existing share policy.
- 2026-11-27 review. Keep the four work streams. Require signed-in viewer acceptance before signing off either copied-link journey, and use current, labelled and history-only revisions to exercise the actual access rules.

## Outcomes & Retrospective
