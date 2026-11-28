-- An append-only record of the facts Mori indexes. Writers hold a transaction
-- advisory lock while inserting, so positions follow commit order and a reader
-- resuming after a position never skips a later commit. Erasure deletes a
-- publication's earlier entries and appends one tombstone without its slug.
CREATE TABLE hanmoto.association_changes (
    position bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    publication_id text NOT NULL,
    state text NOT NULL CHECK (state IN ('associated', 'dissociated', 'erased')),
    project text,
    slug text,
    lifecycle text NOT NULL CHECK (lifecycle IN ('active', 'archived', 'erased')),
    current_revision text,
    current_sequence bigint,
    recorded_at timestamptz NOT NULL,
    CHECK ((state = 'erased') = (project IS NULL AND slug IS NULL))
);

CREATE INDEX association_changes_publication ON hanmoto.association_changes (publication_id);

INSERT INTO hanmoto.association_changes
    (publication_id, state, project, slug, lifecycle, current_revision, current_sequence, recorded_at)
SELECT a.publication_id, 'associated', a.project, a.slug, lower(p.state->>'status'),
       p.state->>'current', (p.state->'revisions'->(p.state->>'current')->>'sequence')::bigint, a.associated_at
FROM hanmoto.publication_associations a
JOIN hanmoto.publication_state p USING (publication_id)
ORDER BY a.associated_at, a.publication_id;
