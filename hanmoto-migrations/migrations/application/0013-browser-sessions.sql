CREATE TABLE hanmoto.browser_logins (
    state_digest text PRIMARY KEY,
    browser_digest text NOT NULL,
    destination text NOT NULL,
    verifier text NOT NULL,
    expires_at timestamptz NOT NULL DEFAULT (now() + interval '5 minutes')
);

CREATE INDEX browser_logins_expires_at ON hanmoto.browser_logins (expires_at);

CREATE TABLE hanmoto.browser_sessions (
    session_digest text PRIMARY KEY,
    credentials bytea NOT NULL,
    access_until timestamptz NOT NULL,
    expires_at timestamptz NOT NULL DEFAULT (now() + interval '12 hours')
);

CREATE INDEX browser_sessions_expires_at ON hanmoto.browser_sessions (expires_at);
