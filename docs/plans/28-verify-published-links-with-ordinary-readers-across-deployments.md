---
id: 28
slug: verify-published-links-with-ordinary-readers-across-deployments
title: "Verify published links with ordinary readers across deployments"
kind: exec-plan
created_at: 2026-12-04T21:15:18Z
intention: "intention_01m91e15p6ezz905efvxesshe7"
master_plan: "docs/masterplans/5-publish-to-multiple-hanmoto-servers-with-personal-sign-in.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-12-04T21:15:18Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-04T21:40:22Z
      mode: "implement"
      note: "Reproduce the WebKit viewer origin behavior and preserve the exact Origin check"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-09T14:09:48Z
      mode: "implement"
      note: "Verify live Labs publishing by an ordinary creator and access by a separate Viewer."
---

# Verify published links with ordinary readers across deployments

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A colleague with Viewer access follows the link actually printed by the publishing CLI and reads the authored HTML in a clean browser. Self-hosted operators can reproduce the workflow from the guide. Labs supplies one live rollout.


## Progress

- [x] M1. 2026-12-04. Chromium and WebKit followed the CLI-emitted pinned link in the disposable deployment and rendered the authored marker and stylesheet as Viewer. The current link rendered the second revision. Both made successful publication, revision and grant requests, and an unrelated member saw neither title nor content.
- [x] M2. 2026-12-09. A disposable ordinary creator signed in to the packaged CLI on Labs, published revision 1 and reused the saved login and committed binding for revision 2. A separate Viewer rendered the emitted current link in Chromium and WebKit. Removing Viewer access restored HTTP 403. The December 4 disposable deployment check and operator guides were already in place. [Live ordinary-creator acceptance](../acceptance/2026-12-04-multi-server-publishing.md#labs-ordinary-creator-acceptance-2026-12-09)


## Surprises & Discoveries

2026-12-04. Against a local document served with `Referrer-Policy: no-referrer`, WebKit 27.2 sent `Origin: null` for the viewer's same-origin request mode. Chromium 159.0.8154.6 included the origin. Both included it in CORS mode and omitted Referer. The view-grant POST now uses CORS mode with a locally addressed path, redirect rejection and the shell's self-only connection policy. The server still compares the exact Origin. [Fetch Standard](https://fetch.spec.whatwg.org/#append-a-request-origin-header)




## Decision Log

2026-12-04. Measure success by visible authored content after sign-in. Verify the member viewer's own URL so readers need only the deployment membership and publication role.


## Outcomes & Retrospective

The [disposable acceptance record](../acceptance/2026-12-04-multi-server-publishing.md) captures the CLI and service builds, roles, browser stages and visible content. On Labs the publisher used their own account for creation and a warm update. The disposable Viewer followed the pinned and current links in Chromium. WebKit reproduced the grant denial on the deployed image. Labs promoted the fixed image as `hanmoto-00007`. Both browser engines then rendered revision 2 and its stylesheet from the current URL. Viewer and member permissions were removed from the disposable account after verification. [FRIC-25](../friction-log/25-webkit-automation-hit-a-provisional-target-assertion-during-session-coverage.md) is accepted with separate session and viewer scenarios.

The second Labs pilot verified the publisher's creation capability and lack
of administrator access before publishing. The person became Owner and a
separate ordinary member gained access from a publication-specific Viewer
grant. Both disposable accounts were retired after confirming revocation.
[Live ordinary-creator acceptance](../acceptance/2026-12-04-multi-server-publishing.md#labs-ordinary-creator-acceptance-2026-12-09)




## Context and Orientation

On December 4 the Labs viewer returned 200 for the architecture publication details and current revision, followed by 403 on POST to the revision's view-grant endpoint. The cause needs a browser trace. In `hanmoto-server/viewer/viewer.js` this POST obtains temporary access to the content host. `hanmoto-server/src/Hanmoto/Server/BrowserSession.hs` checks the viewer host, session, allowed routes and request origin. `hanmoto-server/src/Hanmoto/Server/Management.hs` builds viewer URLs from the server's configured viewer base. `tests/acceptance/member-workflows.py` enrolls separate people and `tests/acceptance/member-browser.mjs` drives browsers. Ordinary Viewer can open current or a labeled revision. [Member credential boundary](../adr/014-keep-member-credentials-behind-the-viewer-origin.md) · [Isolated content origin](../adr/006-bind-view-grants-to-isolated-origins.md) · [Labs member rollout](18-roll-out-the-hanmoto-member-experience-on-labs.md)


## Plan of Work

M1 can start using today's CLI with a seeded bearer. Drive the returned pinned and current URLs with separate signed-in browser profiles for publisher, Viewer and unrelated member. For the regression capture status and safe error code separately for publication, revision/current and view-grant requests in Safari or WebKit and Chromium. Compare the browser’s observed origin and configuration with the handler and verify an authorized content entry actually renders its marker and assets. Fix the diagnosed cause and verify the existing cross-origin rejection and sandbox behavior. Repeat under a non-Labs hostname with a different viewer origin from the management endpoint.

M2 joins [configuration](25-configure-named-hanmoto-servers-with-settei.md), [sign-in](26-sign-in-to-a-selected-hanmoto-server-from-the-cli.md) and [repository publishing](27-track-repository-publications-across-hanmoto-servers.md) after all three complete. Document registering a public native client, exact loopback callback, user-file example, obtaining membership/creator and per-publication Viewer, choosing a default or explicit server, adopting an existing publication, resolving conflicts and direct-token automation. Include the packaged install and Nix invocation. Also show the existing browser upload form at the chosen deployment's viewer base under `/manage/new`. Update `docs/user/operate-standalone.md`, `docs/user/publish-and-revise.md`, `README.md`, their documentation indexes/logs as appropriate and `agents/skills/hanmoto-publish/SKILL.md`.

For the live pilot register the public client via the existing operator procedure, distribute a user config example through Labs onboarding and deploy the verified viewer fix there if needed. Keep deployment names, public IDs, enrollment and rollout settings in operator documentation. Enroll one ordinary publisher and a separate ordinary Viewer on the test publication. Repeat the guide with those accounts on Labs and capture evidence in `docs/acceptance/`. [Labs infrastructure](mori://tan/tan-ng-labs)


## Concrete Steps

From the Hanmoto root use the existing HTTPS fixtures and documentation checks:

```bash
nix develop -c just member-viewer-test
nix develop -c just member-publish-test
nix develop -c just browser-isolation-test
nix develop -c just docs-check
```

Extend the viewer recipe for the affected browser engine. From a fresh pilot Git checkout with a configured user-selected server, execute the installed command:

```bash
hanmoto --server labs publish report.html
```

Complete the browser login and remember the publication. Send the returned member URL to the authorized reader for the pilot. Repeat after editing the report and observe the new marker at its current URL.


## Validation and Acceptance

Record the CLI and service versions, configured endpoint and viewer host, browser/version, participant roles, HTTP stage results, revision and visible text for both the non-Labs fixture and live pilot. An unauthorized reader sees neither title nor content. A cold and then warm authorized browser opens the document. Use a labeled revision or a reader with history permission when checking a superseded pinned revision. Keep tokens, OAuth codes, cookies and grant URLs out of logs and evidence. A successful publisher API call alone leaves the reader gate open.


## Idempotence and Recovery

Use a disposable pilot publication and existing restricted roles. Re-read an operator registration before retrying and reuse its public ID. Roll back the affected service revision or retire that deployment's native client separately if necessary. Repeat the failing stage on the same publication. Protect other deployments and existing memberships.


## Interfaces and Dependencies

M1 is independent. M2 consumes the exact member URLs, credentials and normalized publication identity emitted by the other children. The viewer host issues the grant and the content gateway serves the document. Keep the separate console preview available as an operator diagnostic; the release test follows the link emitted by Hanmoto.
