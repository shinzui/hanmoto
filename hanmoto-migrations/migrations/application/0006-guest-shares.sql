CREATE TABLE hanmoto.share_links (
    share_id text PRIMARY KEY,
    publication_id text NOT NULL,
    creator text NOT NULL,
    operation_key text NOT NULL,
    request_digest text NOT NULL,
    token_digest text UNIQUE,
    revision_id text,
    audience text NOT NULL CHECK (audience IN ('Internal', 'External')),
    note text,
    expires_at timestamptz NOT NULL,
    status text NOT NULL CHECK (status IN ('pending', 'active', 'revoked')),
    UNIQUE (publication_id, creator, operation_key)
);

CREATE INDEX share_links_external_current ON hanmoto.share_links (publication_id, expires_at)
WHERE status = 'active' AND audience = 'External' AND revision_id IS NULL;

CREATE TABLE hanmoto.share_facts (
    sequence bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    share_id text NOT NULL REFERENCES hanmoto.share_links (share_id),
    publication_id text NOT NULL,
    kind text NOT NULL CHECK (kind IN ('created', 'revoked')),
    actor text NOT NULL,
    recorded_at timestamptz NOT NULL,
    revision_id text,
    audience text NOT NULL,
    expires_at timestamptz NOT NULL,
    UNIQUE (share_id, kind)
);
