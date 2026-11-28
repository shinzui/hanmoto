# ADR 007. Record share lifecycle and bound redemption

Status accepted, 2026-11-25.

## Context

Guests need access to one publication through a revocable bearer link.
The content gateway authorizes a concrete revision using public keys and
does not read the publication database or En. An API caller can lose the
response after a link has been created.

## Decision

Generate 256 random bits and persist the SHA-256 digest. Reserve the
creation before applying the En relationship. Confirm the relationship
before marking the link active and returning the URL. If a pending request
is retried it can replace the undisclosed digest. A retry after activation
returns the share identity and expiry. The caller can revoke that identity
and create a new link when the original URL was lost.

Append token-free share creation and revocation facts in the same
transactions that make the local state changes. Revoke locally before
removing the En relationship. Erasure clears stored notes and digests.
The separate share host checks link status and expiry, publication lifecycle,
revision availability and the En guest relationship before issuing a grant.
Pinned links retain their concrete revision. Follow-current links resolve a
concrete revision at redemption. The transport integration plan owns delivery of these facts to consumers.

The audience selects the En permission needed to create the link. Both
audiences use the same bearer redemption flow. A member link is the grant-free
viewer URL for the latest or a specific revision. Copying it creates no share
record and grants no role. The viewer checks the recipient’s own revision access
on each open. A browser action labelled “Copy member link” must use that URL. The share host rate limits
the direct connection address, caps the grant at the earlier of link expiry
and the configured grant lifetime, and serves an opaque sandbox.

## Consequences

Revocation blocks new visits as soon as the local transaction commits.
An issued grant can still load content until its expiry or the earlier
withdrawal bound. Deployment owns trustworthy client addressing at ingress,
separate shell and content domains, and redaction of bearer paths from logs.
