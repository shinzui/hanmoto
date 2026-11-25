CREATE TABLE hanmoto.publish_attempts (
    upload_id text PRIMARY KEY,
    publication_id text NOT NULL,
    actor text NOT NULL,
    operation_key text NOT NULL,
    revision_id text NOT NULL,
    manifest text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    manifest_generation text,
    completed boolean NOT NULL DEFAULT false,
    committed boolean NOT NULL DEFAULT false,
    cleaned_at timestamptz,
    expired boolean NOT NULL DEFAULT false,
    UNIQUE (publication_id, actor, operation_key),
    UNIQUE (revision_id),
    CHECK (NOT committed OR (completed AND manifest_generation IS NOT NULL))
);
CREATE INDEX publish_attempts_uncleaned ON hanmoto.publish_attempts (created_at) WHERE cleaned_at IS NULL;

CREATE TABLE hanmoto.manifest_cleanup (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    generation text NOT NULL,
    PRIMARY KEY (publication_id, revision_id)
);

CREATE TABLE hanmoto.revision_text_maps (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    text_map jsonb NOT NULL,
    PRIMARY KEY (publication_id, revision_id)
);
