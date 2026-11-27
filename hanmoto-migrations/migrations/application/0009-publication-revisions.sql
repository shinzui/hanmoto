CREATE TABLE hanmoto.publication_revisions (
    publication_id text NOT NULL,
    sequence bigint NOT NULL,
    revision_id text NOT NULL,
    digest text NOT NULL,
    author text NOT NULL,
    agent_session text,
    published_at timestamptz NOT NULL,
    withdrawn_at timestamptz,
    PRIMARY KEY (publication_id, sequence),
    UNIQUE (publication_id, revision_id)
);

INSERT INTO hanmoto.publication_revisions (
    publication_id, sequence, revision_id, digest, author,
    agent_session, published_at, withdrawn_at
)
SELECT
    p.publication_id, (revision.value->>'sequence')::bigint,
    revision.value->>'revisionId', revision.value->>'digest', revision.value->>'author',
    revision.value->>'agentSession', (revision.value->>'publishedAt')::timestamptz,
    (revision.value->>'withdrawnAt')::timestamptz
FROM hanmoto.publication_state p
CROSS JOIN LATERAL jsonb_each(p.state->'revisions') AS revision
ON CONFLICT DO NOTHING;
