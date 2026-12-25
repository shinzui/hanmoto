CREATE TABLE hanmoto.collections (
    collection_id text PRIMARY KEY,
    title text,
    description text,
    status text NOT NULL CONSTRAINT collections_status CHECK (status IN ('active', 'deleted')),
    owner text NOT NULL,
    created_by text NOT NULL,
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    CONSTRAINT collections_tombstone CHECK (
        (status = 'active' AND title IS NOT NULL)
        OR (status = 'deleted' AND title IS NULL AND description IS NULL))
);
CREATE INDEX collections_updated_desc_id_asc
    ON hanmoto.collections (updated_at DESC, collection_id ASC) WHERE status = 'active';

CREATE TABLE hanmoto.collection_members (
    publication_id text PRIMARY KEY REFERENCES hanmoto.publication_state (publication_id),
    collection_id text NOT NULL REFERENCES hanmoto.collections (collection_id),
    added_by text NOT NULL,
    added_at timestamptz NOT NULL
);
CREATE INDEX collection_members_by_collection
    ON hanmoto.collection_members (collection_id, publication_id);

CREATE TABLE hanmoto.collection_intents (
    collection_id text NOT NULL,
    actor text NOT NULL,
    operation_key text NOT NULL,
    fingerprint text NOT NULL,
    intent jsonb NOT NULL,
    result jsonb,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    completed_at timestamptz,
    PRIMARY KEY (collection_id, actor, operation_key),
    CONSTRAINT collection_intents_completion CHECK ((result IS NULL) = (completed_at IS NULL))
);
CREATE UNIQUE INDEX collection_one_pending_intent
    ON hanmoto.collection_intents (collection_id) WHERE result IS NULL;

CREATE TABLE hanmoto.collection_activity (
    activity_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    collection_id text NOT NULL REFERENCES hanmoto.collections (collection_id),
    source_key text NOT NULL,
    recorded_at timestamptz NOT NULL,
    kind text NOT NULL CONSTRAINT collection_activity_kind CHECK (kind IN (
        'created', 'renamed', 'role_changed', 'owner_transferred',
        'publication_added', 'publication_removed', 'deleted')),
    actor text NOT NULL,
    agent_session text,
    administrative boolean NOT NULL DEFAULT false,
    details jsonb NOT NULL DEFAULT '{}'::jsonb,
    UNIQUE (collection_id, source_key)
);
CREATE INDEX collection_activity_feed
    ON hanmoto.collection_activity (collection_id, recorded_at DESC, activity_id ASC);
