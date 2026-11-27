CREATE TABLE hanmoto.publication_catalog (
    publication_id text PRIMARY KEY,
    title text,
    status text NOT NULL CHECK (status IN ('active', 'archived', 'erased')),
    owner text,
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    current_revision text,
    current_sequence bigint,
    revision_count bigint NOT NULL
);

CREATE INDEX publication_catalog_updated_desc_id_asc
    ON hanmoto.publication_catalog (updated_at DESC, publication_id ASC);

INSERT INTO hanmoto.publication_catalog (
    publication_id, title, status, owner, created_at, updated_at,
    current_revision, current_sequence, revision_count
)
SELECT
    p.publication_id,
    CASE WHEN p.state->>'status' <> 'Erased' THEN m.details->>'title' END,
    lower(p.state->>'status'),
    p.state->>'owner',
    LEAST(COALESCE(stream.created_at, (
        SELECT min((revision.value->>'publishedAt')::timestamptz)
        FROM jsonb_each(p.state->'revisions') AS revision
    )), (p.state->>'lastChangedAt')::timestamptz),
    (p.state->>'lastChangedAt')::timestamptz,
    p.state->>'current',
    (p.state->'revisions'->(p.state->>'current')->>'sequence')::bigint,
    (SELECT count(*) FROM jsonb_object_keys(p.state->'revisions'))
FROM hanmoto.publication_state p
LEFT JOIN hanmoto.publication_metadata m USING (publication_id)
LEFT JOIN kiroku.streams stream ON stream.stream_name = 'publication-' || p.publication_id
ON CONFLICT (publication_id) DO NOTHING;
