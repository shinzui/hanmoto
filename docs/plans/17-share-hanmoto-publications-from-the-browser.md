---
id: 17
slug: share-hanmoto-publications-from-the-browser
title: "Share Hanmoto publications from the browser"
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
      note: "Distinguished member URLs from bearer shares and matched controls to server permissions"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-28T05:49:31Z
      mode: "implement"
      note: "Implemented member link copy and the external guest link lifecycle"
  reviews:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-11-27T22:09:25Z
      verdict: "approved"
      note: "Distinguished member URLs from bearer shares and matched controls to server permissions"
---

# Share Hanmoto publications from the browser

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).

## Purpose / Big Picture

A person authorized to share can open **Share**, copy a stable member link, or create a time-limited external link. A member link opens through Labs sign-in and uses the recipient's own publication role. A guest can open a valid external link in a clean browser. The person who manages the publication can see active links and revoke one.

## Progress

- [x] M1 (2026-11-27). The share interface copies a current or pinned member link. An entitled ordinary member opens it and an unrelated account cannot read the publication.
- [x] M2 (2026-11-27). An authorized non-admin issues and revokes an external guest link entirely in the browser. A clean guest session can redeem it before revocation and is rejected on a new visit afterwards.

## Surprises & Discoveries

## Decision Log

- 2026-11-27. A member link points to the canonical signed-in viewer, where the recipient's existing role determines access. External links carry independent bearer authority and use the separate share host.

## Outcomes & Retrospective

`just member-share-test` passed with an ordinary owner, an entitled reader, an unrelated member and a clean guest browser. A copied latest link followed the next publish, and the selected revision link stayed pinned. The guest link opened the first revision and its relative stylesheet. The active list omitted the secret URL, a reader could neither create nor revoke, and a fresh guest received 404 after revocation. The same creation key recovered a lost response after reload and allowed the owner to revoke and replace the link. The dialog returned focus to Share.

`just interface-test` and `just share-test` passed. The browser reuses the existing guest lifecycle and lets the server authorize each operation.

## Context and Orientation

`hanmoto-api/src/Hanmoto/Api/Publication.hs` defines share creation, listing and revocation. `hanmoto-server/src/Hanmoto/Server/Management.hs` calls En to authorize those operations. `hanmoto-server/src/Hanmoto/Server/GuestShell.hs` serves the guest host. `config/publication.en` specifies member-view and share capabilities. Extend browser assets under `hanmoto-server/viewer/` and the publication detail action area at `/manage/publications/{publication}`. Current and pinned URLs are the same links readers and publishers already use.

Share records include an ID, lifecycle state and expiry. The secret guest URL is returned only when a link is created. Subsequent lists provide link metadata. A guest redemption creates a short-lived view grant for the actual published bytes. Revocation blocks a new redemption immediately, and a grant issued earlier can work only until its existing expiry or withdrawal bound. [Sharing guide](../user/share-a-publication.md) · [Management interface guide](../user/build-a-management-interface.md) · [Guest redemption](../adr/007-record-share-lifecycle-and-bound-redemption.md) · [Content isolation](../adr/006-bind-view-grants-to-isolated-origins.md)

## Plan of Work

M1. Add a Share action to publication detail where the caller has internal-sharing authority. Label the choices “Latest revision” and “This revision”. The latest URL is /publications/{publication}. The returned viewerUrl includes /revisions/{revision} and stays pinned. Copying a member URL performs no write. The API’s Internal share audience also mints a bearer link and is unsuitable for this action. Explain in the dialog that people who already have access can open it with their Labs identity. Follow the current behavior on missing or forbidden revisions and keep view grants out of the clipboard. Reuse the publication detail URL fields or construct the same viewer path through the existing route helpers.

M2. Extend the cookie-authenticated mount to allow only the existing share operations needed by the screen. Offer external link creation to callers with external-sharing capability. Pin to a selected revision or current at creation, and use the server’s default expiry when omitted. Explain that anyone with the link can open this fixed revision until expiry. Show the resulting guest URL for copying. Show the returned expiry and explain that the secret URL is available to copy only now. Offer selectable text if clipboard access fails. List active links with `status=active` when the caller has `share_internal`, and offer Revoke when the caller has `manage`. Identify the selected link by revision and expiry and explain that existing content grants can last until expiry. Return focus to Share when the dialog closes and announce copy or revocation only on success. Handle an interrupted creation with the same operation key and guide the manager to revoke and replace an unrecoverable URL. Keep response bodies, clipboard values and guest paths out of browser and deployment telemetry. Use the existing guest shell and content gateway for redemption.

## Concrete Steps

From the Hanmoto root, extend the Playwright setup under `tests/acceptance/` with a seeded publication, a non-admin manager, a reader and an unrelated person. Start a separate clean browser context for the guest. Add `just member-share-test` alongside `just interface-test`. Use the real-provider binary settings in [Operate standalone Hanmoto](../user/operate-standalone.md#verify).

```bash
nix develop
just member-share-test
just interface-test
just share-test
```

The new test should demonstrate member link copy and open, issuance and guest redemption, revocation, and denied sharing by a reader. Existing API and guest tests should continue to pass.

## Validation and Acceptance

Copy a member link and open it with an ordinary reader authorized for the chosen revision. Repeat as an unrelated person and verify that no authored content or title is returned. If the viewer is still in development, check the generated URL and backend permission first. Accept M1 only after the signed-in viewer opens it. Exercise both link choices across a new publish, with a labelled older revision for the view-only reader. Use a non-admin owner or manager with share_external to create a link through **Share**. Open it without a session on the guest host, observe the pinned content and its relative assets, revoke it in the management UI, and visit the same guest URL with a fresh context. Confirm that link metadata appears without the guest URL and that a reader cannot create or revoke external links through a direct API call. Simulate losing the creation response and exercise the link replacement path.

## Idempotence and Recovery

Reuse an idempotency key for a retried create intent. If a response is lost after activation, find the resulting share ID, revoke it, and issue a new link with a new intent. Browser absence of an action is only an affordance. En continues checking each mutation after capability changes.

## Interfaces and Dependencies

Hard prerequisites are M1 of [docs/plans/15-open-hanmoto-publication-links-with-labs-sign-in.md](15-open-hanmoto-publication-links-with-labs-sign-in.md) for browser session and API access and M1 of [docs/plans/16-browse-and-publish-hanmoto-revisions-in-the-browser.md](16-browse-and-publish-hanmoto-revisions-in-the-browser.md) for the detail action area. The signed-in viewer in the former plan's M2 is required to accept the M1 recipient journey. Development against fixtures can proceed earlier. The browser share controls consume the existing guest lifecycle, and the Labs rollout proves both link types in the deployed environment.
