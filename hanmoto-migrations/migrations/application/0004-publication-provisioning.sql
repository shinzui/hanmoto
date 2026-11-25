CREATE TABLE hanmoto.publication_provisioning (
    publication_id text PRIMARY KEY,
    intent_fingerprint text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE hanmoto.publication_role_intents (
    publication_id text NOT NULL,
    actor text NOT NULL,
    operation_key text NOT NULL,
    intent_digest text NOT NULL,
    intent jsonb NOT NULL,
    result jsonb,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (publication_id, actor, operation_key)
);
CREATE UNIQUE INDEX publication_one_pending_role_intent
    ON hanmoto.publication_role_intents (publication_id) WHERE result IS NULL;
