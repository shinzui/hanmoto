# ADR 016. Feed project indexes from a commit-ordered association log

Status accepted, 2026-11-28.

## Context

Mori keeps its own index of which publication holds which slug in a project,
and must keep it current after association, dissociation, moves, erasure and
changes to the current revision. See
`mori://shinzui/mori/okf/improvement-requests/concepts/IR-74`. The association
table from [ADR 015](015-associate-publications-with-canonical-mori-projects.md)
holds only the present, and the event stream holds no project or slug. Mori must
be able to read these facts without any publication authority.

## Decision

Append an immutable entry to `hanmoto.association_changes` in the transaction
that commits each event changing an indexed fact: an association, a
dissociation, a move (a dissociated then an associated entry), erasure, or a
change to the current revision or lifecycle of an associated publication. An
entry holds the publication, state, project, slug, lifecycle, current revision
and sequence, and time. It holds no title, description, owner or share fact.

Take a transaction advisory lock before inserting, so identity positions follow
commit order. A reader that resumes after a position cannot skip a transaction
that committed later with a lower position.

On erasure, delete the publication's earlier entries and append one `erased`
tombstone without project or slug, if any entry existed.

Serve the record at `GET /v1/associations` as a Relay page ordered by position,
whose end cursor resumes after the last entry seen, and resolve slugs at
`GET /v1/associations/resolve`. Both need `can_index`, granted only by the
policy's `indexer` relation.

## Consequences

Replaying from an older cursor returns the same entries in the same order, except
for erased publications, whose history is removed. Consumers key their index by
publication and apply entries in order. Commits that change indexed facts
serialize briefly on one lock; other commits do not take it. Public `hanmoto.v1`
association events may become a second carrier, and this feed stays supported.
