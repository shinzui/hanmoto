# ADR 015. Associate publications with canonical Mori projects

Status accepted, 2026-11-28.

## Context

A publication can be cited from a Mori project as
`mori://<namespace>/<project>/publications/<slug>`, optionally pinned with
`/revisions/<n>`. Mori owns project identity and aliases, and the `publications`
URI kind in `mori://shinzui/mori/okf/improvement-requests/concepts/IR-74`.
Hanmoto owns which publication holds which slug. Publishing must not depend on
Mori, and erasure must remove what the association reveals, as it does for
titles under [ADR 013](013-project-erasable-publication-activity-with-source-facts.md).

## Decision

Record association and dissociation as `PublicationAssociated` and
`PublicationDissociated` events carrying only the actor and time. Keep the
canonical project and slug in `hanmoto.publication_associations`, which is
written in the event transaction and deleted on erasure, and is never rebuilt
from the stream.

Make `(project, slug)` the table's primary key and the publication unique. The
command reads the slug holder before it decides. The commit claims the slug with
`ON CONFLICT DO NOTHING` and rolls back as `slug_taken` if a concurrent command
won.

Normalize the caller's project reference through Mori's `GET /v1/refs/resolve`
when a publication is associated. Store `project.ref` from a `project` result.
An unchanged repeat skips the lookup. A publish without an association never
calls Mori. A publish that requests one publishes first and returns any
association failure, with an operation key that retries it.

Authorize a first association with `can_publish` on the publication and
`can_publish_into` on the En object `project:<namespace>/<name>`. Moving or
dissociating also needs `can_manage`. The command takes the association the
caller was authorized against as a precondition and answers
`association_changed` if it moved.

Accept slugs of lowercase ASCII letters and digits joined by single hyphens, up
to 96 characters. That is a subset of any segment Mori can render.

## Consequences

An agent can associate the explainer it publishes as an editor without being
able to move or remove an existing association. Aliases share one slug space.
Hanmoto renders `moriUri` itself and never asks Mori to resolve a publication.

Projection rebuild leaves associations in place. Consumers of project and slug
read them from the application schema, because the stream does not hold them.
[ADR 016](016-feed-project-indexes-from-a-commit-ordered-association-log.md)
records them for Mori with erasure tombstones.

In the Kikan deployment Kikan-En owns the `project` object. Whether project
roles grant publication roles is not decided here.
