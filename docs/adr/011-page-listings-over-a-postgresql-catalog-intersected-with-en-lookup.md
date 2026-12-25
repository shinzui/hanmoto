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

The cross-publication creator share listing intersects the caller's
`share_internal` lookup with issued links recorded under that caller on active
publications. The publication lifecycle check matches the per-publication list.
The deployment share listing uses the administrator policy check in
[ADR 010](010-administer-publications-through-an-inherited-en-policy-relation.md).
Its owner filter follows the current publication catalog owner, so transferring
ownership changes administrator filter matches while preserving the link's
recorded creator. Both listings project publication titles from the catalog.

Use Relay keyset paging on update time descending and publication ID ascending.
Use descending sequence within one publication's revision history and
activation time descending, then share ID ascending, for share listings. Malformed
query arguments, filters and cursors share one JSON 400 schema. A filter error
carries the `invalid_filter` code and the parameter name.

Collection listings use the same intersection with En for active collections,
following [ADR 022](022-share-roles-across-publications-through-an-en-collection-relation.md).
Keep update time descending, then collection ID ascending, as the default
to preserve existing cursors. For `sort=title`, PostgreSQL computes the first
100 characters of the trimmed, lowercased title under its default collation.
Use that same value in the cursor and the ordering, then collection ID
ascending to break ties. This bounds the cursor even for long titles.

Collection suggestions apply the same visibility and relation checks before
limiting results. Rank title prefixes ahead of matches after a space and
other substrings, then order by full normalized title and ID. Use recent
updates for blank input. Return at most 20 results and use one extra row
to report `hasMore`. The picker narrows the query instead of paging through
a ranking that changes with each keystroke.

## Consequences

A page cannot expose title metadata from outside the En-authorized set. En
still returns the full visible ID set before PostgreSQL can produce the first
page. The CLI follows revision cursors and emits a single JSON array.
