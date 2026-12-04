# ADR 014. Keep member credentials behind the viewer origin

Status accepted, 2026-11-27.

## Context

A Labs reader opens a stable current or pinned publication URL. The same signed-in
person may use the catalog and management actions. Shomei supplies active identity
and En checks the person against the publication on every operation. The bearer
API also serves CLI, agent and independent management clients.

## Decision

Enable the browser login only on deployments that configure a dedicated confidential
Shomei client. Use the configured HTTPS issuer and exact viewer callback. Bind
authorization code exchange to S256 PKCE, one-use state and a short-lived viewer
cookie held by the initiating browser. Restore a validated local path after sign-in.

Keep an opaque, host-only viewer cookie and store its digest in PostgreSQL. Encrypt
the access and refresh tokens with an application-scoped AES-256-GCM key and bind
the ciphertext to the session row. Expire sessions after twelve hours and prune
expired entries. Refresh under a row lock so concurrent replicas and tabs use the
same rotated access token. Logout deletes the application session.

Dispatch only allowlisted methods and paths at `/app/api/v1` on the configured viewer
host. For mutations, including issuing a view grant, require its exact browser
Origin. Remove browser-supplied authorization and delegation headers before
reusing the native handlers with the held access token. The native handlers check
Shomei and En. Use Fetch's CORS mode for the locally addressed viewer API so
WebKit sends the viewer Origin on POST under the shell's no-referrer policy.
The same-origin connection policy and redirect rejection keep these requests
on the viewer host. Guest redemption and authored content run on separate hosts.

## Consequences

Browser credentials stay outside browser JavaScript and application content. The
API service requires the browser client secret and a shared encryption key across
replicas when browser sign-in is enabled. Rotating that key requires reauthentication.
The native bearer API and its opt-in CORS policy continue to support other clients.
Deployment validation checks that the release hook and content gateway receive no
browser settings.
