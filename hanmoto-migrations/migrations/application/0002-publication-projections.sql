CREATE TABLE hanmoto.publication_state (
    publication_id text PRIMARY KEY,
    stream_version bigint NOT NULL CHECK (stream_version > 0),
    state jsonb NOT NULL
);

CREATE TABLE hanmoto.publication_metadata (
    publication_id text PRIMARY KEY,
    details jsonb NOT NULL
);

CREATE TABLE hanmoto.revision_metadata (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    details jsonb NOT NULL,
    withdrawal_reason text,
    PRIMARY KEY (publication_id, revision_id)
);

CREATE TABLE hanmoto.label_names (
    publication_id text NOT NULL,
    label_name text NOT NULL,
    label_id text NOT NULL,
    PRIMARY KEY (publication_id, label_name),
    UNIQUE (publication_id, label_id)
);

CREATE TABLE hanmoto.publication_receipts (
    publication_id text NOT NULL,
    actor text NOT NULL,
    operation_key text NOT NULL,
    intent_digest text NOT NULL,
    result jsonb NOT NULL,
    PRIMARY KEY (publication_id, actor, operation_key)
);

CREATE TABLE hanmoto.blob_references (
    publication_id text NOT NULL,
    revision_id text NOT NULL,
    digest text NOT NULL,
    PRIMARY KEY (publication_id, revision_id, digest)
);
CREATE INDEX blob_references_by_digest ON hanmoto.blob_references (digest);
