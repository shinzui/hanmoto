---
id: 15
slug: open-hanmoto-publication-links-with-labs-sign-in
title: "Open Hanmoto publication links with Labs sign-in"
kind: exec-plan
created_at: 2026-11-27T21:20:18Z
intention: "intention_01m8fe87rfejhvtr4m9bk1frsr"
master_plan: "docs/masterplans/3-make-hanmoto-usable-for-labs-members.md"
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
      note: "Bound callbacks to the initiating browser and corrected the issuer fixture and revision roles"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-28T05:26:51Z
      mode: "implement"
      note: "Implemented the browser session boundary and member viewer"
  reviews:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-11-27T22:09:25Z
      verdict: "approved"
      note: "Bound callbacks to the initiating browser and corrected the issuer fixture and revision roles"
---

# Open Hanmoto publication links with Labs sign-in

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).

## Purpose / Big Picture

A non-admin opens a current or pinned publication URL. Hanmoto reuses an existing Labs sign-in or takes the reader through the Labs passkey screen, then opens the intended revision if En allows it. Browser code uses the Hanmoto session without asking a person to handle credentials. The same browser session will support the catalog, uploads and sharing.

## Progress

- [x] M1 (2026-11-27). A real disposable Shomei authorization-code roundtrip establishes a browser session and `/app/api/v1/session` returns the ordinary person's identity and capabilities. Expired and revoked sessions, callback replay, and foreign-origin writes are handled as specified.
- [x] M2 (2026-11-27). Current and pinned links open with existing and fresh browser sessions. A denied reader sees a useful message without publication metadata. Authorized pages still render from the sandboxed content gateway.

## Surprises & Discoveries

- The viewer's isolation fixture used the old flat publication detail body. The real endpoint returns `summary` and `capabilities`, so the viewer and fixture now use the typed contract.
- The fixture issuer holds the redirect for the moved-callback check because Playwright did not route the later redirect. [FRIC-18](../friction-log/18-playwright-route-does-not-capture-a-later-oauth-redirect.md)

## Decision Log

- 2026-11-27. Build the browser session into the existing viewer service. The application can keep Shomei credentials server-side and pass the verified person into the current management path. The browser and bearer entry points have distinct authentication boundaries.

## Outcomes & Retrospective

`just member-viewer-test` passed with real Shomei 0.4.0.0 and En, Chromium over HTTPS, and two API replicas. It proved browser-bound one-use authorization, an ordinary session, one refresh across concurrent requests, logout, provider revocation, and application expiry. Current and pinned routes loaded their sandboxed content, and moving the label or removing the publication role removed reader access. The provider fixture, rather than the live passkey screen, supplied the initial Shomei session.

`just interface-test`, `just browser-isolation-test`, and `just deployment-render-test` passed. The browser credential boundary is recorded in [ADR 014](../adr/014-keep-member-credentials-behind-the-viewer-origin.md). FRIC-18 was resolved in the disposable issuer fixture.

## Context and Orientation

`hanmoto-server/app/Main.hs` creates the management application. `hanmoto-server/src/Hanmoto/Server/App.hs` composes the typed API, viewer middleware, and separate guest host. `hanmoto-server/src/Hanmoto/Server/Viewer.hs` embeds `hanmoto-server/viewer/index.html` and `hanmoto-server/viewer/viewer.js`. Currently the page asks for a bearer token. `hanmoto-server/src/Hanmoto/Server/Shomei.hs` verifies access tokens, and `hanmoto-server/src/Hanmoto/Session/Handler.hs` returns capabilities. `nagare/Config.hs` renders the API service settings and public hosts.

Shomei authenticates a person, and En decides what that person may open. PKCE binds a browser's authorization code to the login that requested it. The Nagare auth portal publishes discovery, authorization, and token exchange and uses the browser's existing Labs session. The token audience in Labs is `nagare-access`. The platform ADR's artifact-level URI is pending. See mori://shinzui/nagare, project-relative `docs/adr/0040-the-auth-portal-origin-serves-shomei-s-oidc-endpoints-through-the-enforcer.md`. See also mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1 for interactive session introspection.

The existing decisions require fresh revision checks, exact iframe origin, an opaque browser sandbox, and signed, short-lived grants. Browser-origin settings on the public bearer API are opt-in. Scoped browser routes can reuse management behavior on the viewer host without requiring cross-origin authentication. Summarize the implemented session boundary in an ADR and update the viewer description after acceptance. [Authority](../adr/005-gate-management-on-publication-authority.md) · [Content isolation](../adr/006-bind-view-grants-to-isolated-origins.md) · [HTTP boundary](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md)

## Plan of Work

M1. Add a browser session module under `hanmoto-server/src/Hanmoto/Server/` and wire it through `Main.hs`, `App.hs` and `nagare/Config.hs`. Configure the exact public issuer, client ID, callback and confidential client secret for the server. Use an authorization-code flow with PKCE S256, per-login state, a short-lived one-use transaction, bound to a short-lived host-only browser cookie, and a local return path limited to the catalog, viewer and publication management routes. Start with a registered client and exercise the real provider roundtrip before adding the rest of the browser UI. A callback with an expired transaction, bad state, reused code or invalid destination can lead only to a fresh local sign-in. Check the callback issuer against configuration and consume state atomically only for the initiating browser. Exchange the code server-side with the registered callback, PKCE verifier and client authentication. On cancellation or expiry show an explicit retry that retains the validated destination. The application uses the access token and existing introspection to establish person authority.

Persist an opaque session identifier in a newly generated viewer-host-only `Secure`, `HttpOnly`, `SameSite=Lax` cookie with path `/`. Keep credentials and refresh state server-side, bounded by session lifetime, with encryption for retained token values and an app-scoped encryption secret. Use the application PostgreSQL database for transactions and sessions and register the migration under `hanmoto-migrations/migrations/application/`. Expire and prune abandoned login and session rows. Serialize concurrent refresh for a session so refresh-token rotation supports multiple tabs and workload replicas. Handle logout by deleting the Hanmoto session and clearing its cookie. For an expired session, API fetches return a non-cacheable 401 problem. The page offers a sign-in action and returns to the pending task without automatically repeating a mutation. A provider outage offers Retry and preserves the session. Do not log cookies, callback parameters or tokens.

Mount a narrowly routed cookie-authenticated API at `/app/api/v1` on the viewer origin. Reuse the existing bearer verification and management handlers with the server-held user access token. Match the configured viewer host and an explicit method and route before dispatch to the corresponding native /v1 handler. Keep the guest-host rejection in `GuestShell.hs` ahead of this dispatch. Start with session, publication detail, current revision, pinned revision and view grant routes. Strip caller `Authorization` and `X-En-Biscuit` and inject only the server-held interactive person credential at the mount. For state-changing requests, including grant issuance and logout, require a same-origin browser request with an exact `Origin`. Keep the native `/v1` bearer entry point, guest host and content host separate. Return private, non-cacheable responses on authenticated browser routes. Keep browser sign-in configurable for other standalone deployments.

M2. Route current and pinned viewer links through the authenticated shell when browser sign-in is enabled. Send a reader without a session to sign-in once, then return to the same valid local path. Use the original viewer URLs and exact-origin sandbox. Use session renewal while a usable session exists, with a sign-in action when it expires. Keep access-denied and unavailable messages free of publication metadata. Preserve the guest shell and the development path when browser sign-in is disabled.

## Concrete Steps

From the Hanmoto root, extend `tests/acceptance/standalone_stack.py` with a disposable OIDC client and add a Playwright journey under `tests/acceptance/`. Follow the provider binary and browser setup already used by `just interface-test`. Expose the new journey through `just member-viewer-test`, using real Shomei and En, HTTPS at the browser boundary, and an isolated content origin. The existing fixture uses bearer transport. Add a test-only HTTPS issuer front end with a login page and a host-only issuer session. Preserve the authorize return URL across login, and forward the fixture person’s bearer server-side on the authorize request. Point discovery, issuer checks and browser redirects at that front end. Send token exchanges to the issuer and retain Hanmoto’s separate private Shomei endpoint and credential for introspection. Exercise real Shomei code issuance, exchange and En checks in both session states. The live Labs passkey path is covered by the reader pilot.

```bash
nix develop
just member-viewer-test
just interface-test
just browser-isolation-test
just deployment-render-test
```

With `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER` and `EN_MIGRATE` set in that shell, the new journey should finish with one ordinary reader, one denied reader and repeatable current and pinned reads. The existing journeys and render validation should also pass.

## Validation and Acceptance

M1 begins with a browser callback through a real Shomei server. Prove `/app/api/v1/session` returns the expected person's subject with no administrator capability. Exercise sign-in already present at the issuer, refresh with two concurrent browser requests, logout and session revocation. Check that an anonymous request, a caller-supplied identity header, a replayed callback, a callback moved to another browser, a request to the mount on the guest host, and mutations with missing or foreign Origin all fail. Inspect browser storage and requests to confirm the only persistent Hanmoto browser credential is its opaque cookie and the cookie does not reach the guest or authored-content hosts.

M2 uses a visible publication with two revisions. Give an ordinary viewer access to the publication and put a label on the older revision. Open a direct current link and that pinned older link, starting with and without a session. Assert their contents, retained URLs and the actual sandboxed iframe. Remove the label and verify the viewer loses access to the older revision while an editor with history access can still open it. On denial suggest contacting the sender. Offer a way back to Publications when the catalog is enabled. On grant expiry require the reader to choose Refresh access before issuing a fresh grant, including when the embedded document signals expiry. A different ordinary person lacking the publication role cannot load either revision, and an anonymous native API call still returns 401. Repeat after an En view grant is removed. Existing content grant expiry and cache bounds stay subject to the isolation contract. The Labs passkey and ingress proof belongs to the rollout plan.

## Idempotence and Recovery

Consume login transactions once and recover with a fresh authorization request. Use the existing release migration path and a documented rotation or reauthentication procedure for the session encryption secret. Use isolated fixture state for browser tests. If browser sign-in must be disabled, preserve existing IDs, URLs and bearer clients while the next rollout repairs the session integration.

## Interfaces and Dependencies

There is no child prerequisite. `/auth/login` accepts a validated local destination, `/auth/callback` completes the configured Shomei exchange, and `/app/api/v1` is the viewer-host browser API mount. M1 supplies this mount and the OIDC launch configuration to [docs/plans/16-browse-and-publish-hanmoto-revisions-in-the-browser.md](16-browse-and-publish-hanmoto-revisions-in-the-browser.md), [docs/plans/17-share-hanmoto-publications-from-the-browser.md](17-share-hanmoto-publications-from-the-browser.md), and [docs/plans/18-roll-out-the-hanmoto-member-experience-on-labs.md](18-roll-out-the-hanmoto-member-experience-on-labs.md). M2 supplies the viewer routes to the Labs reader pilot. Follow the repository's Mori dependency lookup convention before selecting OAuth or session libraries.
