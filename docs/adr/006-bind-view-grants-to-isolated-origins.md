# ADR 006. Bind view grants to isolated origins

Status accepted, 2026-11-25.

## Context

Published HTML can run authored scripts. The member shell holds application
authority. The content gateway needs enough information to serve one revision
without an identity provider or database.

## Decision

Mint an Ed25519 grant after a fresh revision-specific authority decision. Its
claims bind a concrete publication and revision, subject, exact HTTPS content
origin, expiry and key ID. Give the gateway a bounded active and previous
verification set and a read-only storage adapter. Use a per-publication DNS
label under a separate registrable domain. Production TLS and DNS belong to
the deployment gate. The deployment does not require a Public Suffix List entry.

Put the grant in the path so relative assets carry the same authority. Redirect
the grant root to the canonical entry path within that grant. Keep manifest
freshness at or below 30 seconds, including the freshness advertised for cached
assets. The response freshness also ends at grant expiry. The expiry page sends
a credential-free signal to the shell, which checks its frame and requests a
fresh authorization decision before issuing a replacement link.

The standalone viewer resolves current and pinned routes through the same
management API. When member sign-in is configured, the viewer uses its host-only
session to call the browser API mount. The standalone development viewer can
still hold a manually entered bearer in memory. The shell renders the title and
revision after grant issuance and restricts its frame to the exact content origin
derived for the publication. The reader initiates reauthorization after expiry,
including when authored content emits the expiry signal.
[Viewer credential boundary](014-keep-member-credentials-behind-the-viewer-origin.md)

Serve the member iframe and direct loads with an opaque sandbox. Permit scripts,
styles and media from the content origin and the specified inline data sources.
Limit embedding to the configured shell origins. Use no-referrer and disable
forms, popups and top navigation through the CSP sandbox. Keep same-site CORP
on documents and errors. Grant-checked scripts, styles, images, fonts and media
use cross-origin CORP so browsers can load them from an opaque frame. Eligible
CORS responses permit the opaque origin without credentials. See [FRIC-8](../friction-log/8-same-site-resource-policy-blocks-relative-assets-in-the-opaque-iframe.md).

Serve the verified UTF-8 entry with an explicit charset and append the selection
bridge after manifest hashing. The bridge accepts a port from its configured
parent origin and authorized window. The shell binds its port to the active
frame and authorized revision. It sends the candidate's Unicode scalar
positions and quote to the authenticated Hanmoto API.

Observe an artifact delivery only after an authorized HTML entry GET reads the
full authored body and flushes the response including the bridge. The optional
observer receives the publication, concrete revision and completion time.
Grant issuance, redirects, assets, HEAD requests and interrupted streams yield
no observation. Each completed network reload counts again. A browser cache
hit has no gateway request. Keep these observations out of the management
activity feed and preserve the reader's response on observer failure.

The discussion source checks fresh publication authority and the owner-held
Mori association. The descriptor uses the unpinned association for discovery
and returns the exact revision number, authored manifest digest and grant-free
viewer link. Capture validation compares the candidate with the private text
map for that number and digest. Danwa owns the original snapshot after
attachment. Later resolution checks permission on current and uses the saved
quote and context even after withdrawal of the original. Multiple matches
remain ambiguous unless the saved context identifies one occurrence.

## Consequences

Author bytes and their digest stay stable. Active documents load their local
assets without access to application cookies or another publication's origin.
A withdrawn page stops serving on fresh loads within the configured manifest
cache lifetime. The grant and viewer shell are separate from the later guest
link lifecycle. Hanmoto owns its standalone viewer. The Kikan member shell integrates with
the same contract through mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18.
