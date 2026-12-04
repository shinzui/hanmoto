---
id: 26
slug: sign-in-to-a-selected-hanmoto-server-from-the-cli
title: "Sign in to a selected Hanmoto server from the CLI"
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
      at: 2026-12-04T21:45:08Z
      mode: "implement"
      note: "Wire Shomei's native public client and the verified person session into the CLI"
---

# Sign in to a selected Hanmoto server from the CLI

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

An enrolled engineer selects a Hanmoto server, publishes with the account they sign into in their system browser, and reuses that session on later runs. A workstation can hold sessions for two deployments with different accounts.


## Progress

- [x] M1. 2026-12-04. A disposable public Shomei client completed a Chromium authorization-code handoff and published revision 1 as the fixture creator. The management API reported the creator as Owner. The fixture denied a member without creation rights and caught an occupied callback port before mutation.
- [x] M2. 2026-12-04. The packaged macOS binary passed Keychain reuse, concurrent refresh through two aliases, interrupted rotation recovery, account mismatch and logout isolation. The x86-64 package passed storage, rotation and logout against a real GNOME Keyring Secret Service with a fixture OAuth issuer in a Linux container.


## Surprises & Discoveries




## Decision Log

2026-12-04. Use the Shomei public authorization-code client type for desktop sign-in. The public identifier belongs to each operator's registration. Personal accounts determine authorship and permissions.


## Outcomes & Retrospective

The packaged CLI published via public-client sign-in on the disposable deployment and the ordinary Viewer rendered its returned link. In Labs the publisher's own browser session created revision 1 and its Keychain-backed warm session published revision 2. The native flow stores only the rotating refresh credential under the verified target and account. [Acceptance](../acceptance/2026-12-04-multi-server-publishing.md)




## Context and Orientation

Begin after [named server configuration](25-configure-named-hanmoto-servers-with-settei.md) is complete. Its resolved target includes the service endpoint and optional issuer, client ID and exact loopback callback. Shomei supplies identity. En checks deployment membership, creation and publication roles. `GET /v1/session` in `hanmoto-server/src/Hanmoto/Session/Handler.hs` reports the verified subject and `person` or `agent`. A native OAuth client uses the system browser and returns to an HTTP listener on the user's loopback interface. Kotei already does this with Shomei. Inspect that client through Mori for reusable pieces and check upstream releases before choosing dependency bounds. [Publication authority](../adr/005-gate-management-on-publication-authority.md) · [Interactive-session decision](mori://shinzui/shomei/okf/adrs/concepts/ADR-1) · [Kotei client](mori://shinzui/kotei/packages/kotei-client)


## Plan of Work

M1. Extend `tests/acceptance/member_stack.py` and `tests/acceptance/member-workflows.py` with a public client registered on the test issuer. In `hanmoto-client/app/Main.hs` consume the selected target before constructing the normal API connection. Verify discovery's issuer, open the browser for scope `openid` and request authorization code with S256 PKCE, a random verifier whose hash goes to the browser and whose original goes to the token endpoint. Bind the configured loopback address before opening the browser. Shomei compares callbacks exactly. Use random one-time state, verify callback path and state, exchange the code once with the public client ID, and close the listener on return, timeout or cancellation. Give a specific error for an occupied port. Validate `GET /v1/session` before writing. Test person ownership, a member denied creation, and a failure before publication when a callback cannot complete.

M2. Keep access tokens in process memory. Use macOS Keychain and Linux Secret Service for the rotating refresh credential. Index by normalized management endpoint, issuer, client ID and person, with an active account pointer per target. Serialize refresh across processes using that identity, including two aliases for one target. Save the replacement credential before issuing further work. `hanmoto --server NAME auth logout` removes only the selected login. A changed endpoint, issuer or client registration requires a new login. Handle a locked store, revoked token and noninteractive session with an actionable recovery path. The existing direct bearer workflow remains available for automation. Avoid browser launches during diagnostics or with a supplied token file.

Print the server and verified subject to stderr. Preserve JSON stdout and existing publish behavior. Return the pinned member viewer URL from the chosen server plus a current link based on that server's configured viewer base. The management endpoint can differ from the viewer origin. A reader fetches a short-lived content grant only after signing in. [Member viewer credentials](../adr/014-keep-member-credentials-behind-the-viewer-origin.md)


## Concrete Steps

From the repository root run the existing commands after adding public-client and two-profile cases to their fixtures. For the desktop smoke test use the packaged executable, a configured server named staging, a sample HTML file and a personal creator account.

```bash
nix develop -c just cli-publish-test
nix develop -c just member-viewer-test
nix run .#hanmoto -- --server staging publish report.html
nix run .#hanmoto -- --server staging auth logout
```

At first publish the system browser asks for sign-in and the CLI returns a publication, revision 1 and viewer link. After logout the next interactive command requires sign-in again.


## Validation and Acceptance

Run the same binary against two disposable servers under arbitrary names, including two endpoints sharing an issuer. Verify cold sign-in, warm use, expiry, simultaneous refresh, interrupted rotation, port collision and switching accounts. Logout on A leaves B usable. Check each backend on its supported desktop and use an in-memory store for repeatable failure tests. Verify the ordinary account owns the published revision, no secret reaches stdout, logs or repository files, and an endpoint-only profile explains the direct-token option.


## Idempotence and Recovery

If the provider might have consumed a code, restart sign-in. When refresh state becomes ambiguous, clear only the affected login and reauthenticate as the same subject before resuming an existing publish intent. Keep intact the server's existing operation-key and conflict checks.


## Interfaces and Dependencies

The profile child owns source precedence. This child owns browser launch, token exchange, store operations, session validation and link fields. Use `hanmoto-client/hanmoto-client.cabal` for client modules. Share the authenticated target and subject with repository publishing. The operator of each deployment registers its own CLI client separately from its web viewer client.
