CREATE TABLE hanmoto.publication_activity (
    activity_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    publication_id text NOT NULL,
    source_key text NOT NULL,
    recorded_at timestamptz NOT NULL,
    kind text NOT NULL CONSTRAINT publication_activity_kind CHECK (kind IN (
        'created', 'retitled', 'revision_published', 'current_moved', 'label_set',
        'revision_withdrawn', 'archived', 'restored', 'owner_transferred',
        'role_changed', 'share_created', 'share_revoked', 'erased'
    )),
    actor text NOT NULL,
    agent_session text,
    revision_id text,
    revision_sequence bigint,
    details jsonb NOT NULL DEFAULT '{}'::jsonb,
    UNIQUE (publication_id, source_key)
);

CREATE INDEX publication_activity_feed
    ON hanmoto.publication_activity (publication_id, recorded_at DESC, activity_id ASC);
