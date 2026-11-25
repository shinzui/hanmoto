---
id: 5
slug: serve-isolated-revisions-and-revocable-guest-links
title: "Serve isolated revisions and revocable guest links"
kind: exec-plan
created_at: 2026-11-24T19:07:19Z
intention: "intention_01m87f6xr0eeh8rhc8eehe3tzd"
master_plan: "docs/masterplans/1-bootstrap-the-hanmoto-publication-service.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-24T19:07:19Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T05:38:33Z
      mode: "implement"
      note: "Implement locally signed revision grants and the isolated gateway"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T13:09:40Z
      mode: "update"
      note: "Define standalone acceptance with Shomei and En and scope Kikan dependencies to its integration."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T13:56:13Z
      mode: "implement"
      note: "Implement the standalone viewer and verify it against the signed gateway in Chromium"
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T15:38:02Z
      mode: "implement"
      note: "Implement guest links and verify real providers, lifecycle and Chromium isolation"
---

# Serve isolated revisions and revocable guest links

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A member can open one authorized revision and a guest can open an expiring link to just the shared page. The browser loads authored HTML and relative assets on an isolated origin. See §§6–7 and 10 of the [initial specification](../initial-spec.md).

## Progress

- [x] M1. A locally signed grant loads exactly one revision through a read-only gateway and passes Chromium isolation checks.
- [x] The standalone Hanmoto viewer opens authorized revisions and refreshes grants through the direct management API. Chromium exercised the viewer and actual gateway using fixture authority. Live Shomei and En evidence belongs to EP-7.
- [x] M2. Pinned and follow-current guest links enforce authority, expiry, revocation and lifecycle bounds through the actual gateway. On 2026-11-25 the packaged CLI, real En and Shomei, migrated PostgreSQL and Chromium completed the disposable run.

## Surprises & Discoveries

Chromium blocked same-site CORP on scripts and styles loaded by the opaque sandbox. The gateway applies a grant-bound exception for declared assets. Documents and errors keep same-site CORP. See [FRIC-8](../friction-log/8-same-site-resource-policy-blocks-relative-assets-in-the-opaque-iframe.md).

## Decision Log

- 2026-11-25. Use the Ed25519 view grant and dedicated read-only gateway described in [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md). Cap manifest freshness at 30 seconds. Keep the frame opaque and use a parent-initiated message port for selection.
- 2026-11-25. Serve the standalone viewer at the CLI's pinned revision URL and at the publication URL for current. Use the existing direct bearer API with a reader-supplied Shomei access token kept in memory. Scope the shell to one content origin and require a reader action to refresh after the bound frame signals expiry.

- 2026-11-25. Store the share lifecycle and token-free create/revoke facts in PostgreSQL. En confirms redemption through a guest relation, and Hanmoto owns link status, expiry and the selected revision. See [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md).

## Outcomes & Retrospective

Local HTTP tests cover host and revision binding, expiry, key overlap and retirement, undeclared paths, security headers, author-byte digest stability and withdrawal at the cache boundary. Chromium loads relative scripts, styles and fonts across the fixture TLS domains. The browser checks block shell-cookie and application API access, cross-publication DOM access, local storage, popups and untrusted parent framing. The selection bridge returns the normalized quote only through the bound frame channel. Reloads demonstrate withdrawal and the expiry signal.

The production shell assets are embedded in the management application and served when grant signing is configured. The Chromium fixture uses those assets and the content gateway to check current and pinned loads, invalid credentials, full-screen navigation, expiry, refresh and denial after revocation.

The separate `hanmoto-gateway` executable takes `HANMOTO_CONTENT_DOMAIN`, `HANMOTO_SHELL_ORIGINS` and `HANMOTO_VIEW_VERIFY_KEYS_FILE`. The key file is an array of `[key ID, unpadded base64url public key]` pairs for the active and optional previous key. Choose `HANMOTO_GATEWAY_FS_ROOT` or `HANMOTO_GATEWAY_BUCKET`. EP-7 supplies production TLS, origins and credentials. The guest shell uses the accepted standalone Shomei and En management binding. The Kikan member viewer is tracked by mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18.

`just share-test` verified that pinned links remain on the original revision, explicit follow-current links move with the current pointer, and publication results count only external follow-current links. The runner checked role denial, exact retry without redisclosing a token, hash-only storage, En denial, expiry, idempotent revocation, archive and restore, withdrawal, erasure, rate limiting and the expiry of a previously issued grant. Chromium loaded the actual guest shell and opened its content full-screen on a separate origin. [FRIC-8](../friction-log/8-same-site-resource-policy-blocks-relative-assets-in-the-opaque-iframe.md) remains accepted with the grant-checked asset policy.

## Context and Orientation

Start with the authorized actor and revision lookup accepted at [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md) M1, the committed manifest reader, and local publication fixtures. The viewer shell is trusted UI. The content origin runs untrusted HTML. A view grant is a short-lived signature bound to one resolved revision. A share token is a longer-lived random secret redeemed at the share host. Use separate routes, purposes, key material and logs. The role schema belongs to mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6. mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-4 permits separate executables under the six-package service layout. mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-5 governs deployment settings. No local ADR existed at creation.

## Plan of Work

M1. Add principal grant issuance to the API after the target-revision En check. Sign Ed25519 claims for publication, revision, subject, exact content origin, key ID and expiry, default ten minutes. Give the gateway only the active/previous verification keys, allowed shell origins, bounded cache settings and read-only storage credentials. Provide a dedicated hanmoto-gateway executable with its own boot path. Resolve /~g/<grant>/<file-path> against the request host and verified manifest. Use HTTPS, per-publication subdomains on a separate registrable domain, and reject malformed or undeclared paths. Enforce the <=30 second manifest cache including cached blobs and revalidation paths. Bound browser freshness by both withdrawal and grant expiry and test reloads. Never promise to retract bytes already delivered. Stream the declared type. Apply the §6.3 headers on success, denial, expiry and errors, including the explicit CSP, Permissions-Policy and private caching rules. Protect direct top-level loads as well as framed pages. Keep grants and share URLs out of access logs and referrers.

Deliver a Hanmoto-owned viewer for standalone readers. The Kikan member shell consumes the same grant and isolation contract through mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18. Exercise sandbox allow-scripts on a separate domain, with external network, forms, popups, top navigation and same-origin privileges disabled by default. Validate actual relative scripts/styles/fonts under opaque iframe origins and restrictive resource headers. Record effective CSP, sandbox/PSL choices and necessary compatibility decisions in a local ADR. Use an expiry page/refresh exchange that requires the shell to reauthorize. Establish the §10 selection bridge protocol against the canonical text fixture, verifying sender window and trusted origins in both directions. Address opaque sandbox origins explicitly, for example with a shell-initiated, per-frame channel carrying no credentials. Treat bridge messages as untrusted selections. Injected bridge bytes must leave the revision digest stable. Discussion UI is later work.

M2. After the standalone management bindings in [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md) are accepted, implement share create/revoke, hash lookup and guest shell in the management workload. Mint 256 random bits, show base64url token once and store only SHA-256. Keep raw tokens out of events, logs and operation receipts. Resolve ambiguous creation retries through the identified share or an explicit revoke/reissue flow. Require can_share_internal or can_share_external as appropriate. Bind issuer, audience, scope, note and expiry, default 7 days and maximum 90 days, configurable. Pin by default. Explicitly following current selects a concrete revision at redemption. Report active external follow-current links when publishing. Rate-limit /s/<token>, verify hash, lifecycle, expiry and the En decision for share_link:<id> before signing. Guest shell shows title/revision, no listing/history and no comments. Expose hanmoto share via the typed client. Cover archiving, withdrawal, erasure, expiry, bounded open-page revocation and key rotation. State revocation bounds in the UI.

## Concrete Steps

In the repo root development shell implement these local targets. Use test hostnames spanning two registrable domains, trusted test TLS, a clock under test control and a real browser. Run both shell and gateway processes and use distinct principals and publications.

```bash
just openapi
just openapi-check
just gateway-test
just share-test
just browser-isolation-test
cabal run hanmoto -- share --help
```

Supply `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER` and `EN_MIGRATE` as the provider binary paths for `just share-test`. Set `HANMOTO_PLAYWRIGHT_MODULE` to the local Playwright `index.mjs` to run Chromium against the guest shell via fixture TLS. The test provisions its own databases and ephemeral service credentials.

## Validation and Acceptance

Exercise a signed page and relative asset, direct full-screen page, unknown path, expired/wrong-host/wrong-revision grant, previous key during rotation and removed key. Check headers on every status. Verify that scripts cannot read session cookies, use the viewer’s API credentials or read a second publication’s storage. Verify normalized text selection and rejection of wrong-frame messages. A pinned guest remains on revision 1 after revision 2, a follow-current link advances, and a viewer lacks external-share authority. Revoked, expired and unknown links are indistinguishable. New visits fail immediately after revocation, fresh loads with old grants stop within one grant lifetime, and withdrawn manifests stop within cache lifetime. Distinguish denied or unavailable from missing bytes and never render a successful blank page.

## Idempotence and Recovery

Use public test verification keys and disposable local signing keys. Roll out a new verification key before signing with it and retain the prior verifier through the longest accepted grant and clock allowance. Retry idempotent revocation and audit cleanup. Never persist bearer values as acceptance artifacts.

## Interfaces and Dependencies

Hard prerequisite is [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md) M1. This plan owns grant wire format, verified-key overlap, shell messaging, share state, share HTTP/CLI and the external-follow count in publish responses. Use the core canonical manifest and local/GCS restricted reader. The gateway needs neither an En connection nor a database connection. Deployed wildcard DNS/TLS, signing key custody and browser proof are [docs/plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md](7-deploy-hanmoto-and-prove-the-publication-use-cases.md).
