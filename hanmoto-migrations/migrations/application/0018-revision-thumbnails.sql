CREATE TABLE hanmoto.revision_thumbnails (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    state text NOT NULL DEFAULT 'pending',
    requested_at timestamptz NOT NULL,
    claim_id text,
    attempts integer NOT NULL DEFAULT 0,
    next_attempt_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    failure text,
    generation text,
    digest text,
    bytes bigint,
    rendered_at timestamptz,
    PRIMARY KEY (publication_id, revision_id),
    CONSTRAINT revision_thumbnails_state CHECK (state IN ('pending', 'ready', 'failed')),
    CONSTRAINT revision_thumbnails_ready CHECK (
        state <> 'ready'
        OR (generation IS NOT NULL AND digest IS NOT NULL AND bytes IS NOT NULL AND rendered_at IS NOT NULL)
    )
);

CREATE INDEX revision_thumbnails_due
    ON hanmoto.revision_thumbnails (requested_at DESC) WHERE state = 'pending';

CREATE TABLE hanmoto.thumbnail_cleanup (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    PRIMARY KEY (publication_id, revision_id)
);

INSERT INTO hanmoto.revision_thumbnails (publication_id, revision_id, requested_at)
SELECT r.publication_id, r.revision_id, r.published_at
FROM hanmoto.publication_revisions r
JOIN hanmoto.publish_attempts a USING (publication_id, revision_id)
WHERE a.committed AND NOT a.expired AND r.withdrawn_at IS NULL
ON CONFLICT DO NOTHING;
