# ADR 011. Page listings over a PostgreSQL catalog intersected with En lookup

Status accepted, 2026-11-27.

## Context

The interface opens on a recent-first listing and fetches histories in pages.
[ADR 003](003-commit-revision-facts-and-receipts-together.md) governs projection
consistency and privacy. [ADR 005](005-gate-management-on-publication-authority.md)
assigns authorization to En.

## Decision

Write the publication and revision catalogs in the transaction that writes the
publication projection and changed metadata. Retain a publication tombstone with
its descriptive fields cleared and remove its revision catalog rows on erasure.

For user listings, intersect the identifiers from En lookup with the catalog in
PostgreSQL. Apply lifecycle, title and relationship filters before paging. Use
En's direct ownership permission for the owned filter. An administrator's
inherited permission extends management authority while each publication keeps
its existing owner.

Use Relay keyset paging on update time descending and publication ID ascending.
Use descending sequence within one publication's revision history. Malformed
query arguments, filters and cursors share one JSON 400 schema. A filter error
carries the `invalid_filter` code and the parameter name.

## Consequences

A page cannot expose title metadata from outside the En-authorized set. En
still returns the full visible ID set before PostgreSQL can produce the first
page. The CLI follows revision cursors and emits a single JSON array.
