CREATE TABLE hanmoto.delegated_sessions (
    issuer text NOT NULL,
    session_id text NOT NULL,
    agent_user_id text NOT NULL,
    represented_user_id text NOT NULL,
    PRIMARY KEY (issuer, session_id),
    CHECK (agent_user_id <> represented_user_id)
);
