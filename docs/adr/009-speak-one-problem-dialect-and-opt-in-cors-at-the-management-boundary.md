# ADR 009. Speak one problem dialect and opt-in CORS at the management boundary

Status accepted, 2026-11-27.

## Context

Browser and CLI clients use the same management routes and authorization
boundary described in [ADR 005](005-gate-management-on-publication-authority.md).
A client needs stable failure codes and must be able to read a failure from its
configured web origin.

## Decision

Serve RFC 9457 problem documents from the typed management routes and the HTTP
boundary. Use one catalog for the status, title, and retryability of each code.
Classify transient database failures as retryable 503 responses and unexpected
store failures as 500 responses with a stable public message. Supply the bearer
challenge for 401 responses and the route's supported HTTP methods for 405
responses. Preserve typed probe responses on the health routes.

Set management CORS through `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`. The default
empty list disables CORS. Answer preflights before authentication, echo the
allowlisted origin and vary the response on `Origin`. Management calls use
bearer credentials supplied explicitly in the request header. CORS does not
grant browser credential mode or change the authorization check.

Browser clients stream missing digests through the publication API's
proxied upload route. The Nagare-managed bucket supplies signed upload URLs
for CLI and agent clients. Nagare's `HANMOTO_NAGARE_UI_ORIGINS` setting maps
to the API service's management allowlist when configured.

Derive OpenAPI from the Servant route types and supply stable operation identifiers
and the Shomei bearer security declaration in the generator.

## Consequences

Browser and CLI clients can branch on the same error codes and distinguish
transient dependency failures from server faults. The live perimeter suite
covers problem response headers and CORS.

See mori://shinzui/haskell-jitsurei/docs/api-rfc9457-problem-details and
mori://shinzui/haskell-jitsurei/docs/api-servant-routes.
