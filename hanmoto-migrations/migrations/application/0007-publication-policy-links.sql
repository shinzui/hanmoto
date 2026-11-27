CREATE TABLE hanmoto.publication_policy_links (
    publication_id text PRIMARY KEY REFERENCES hanmoto.publication_state (publication_id),
    linked_at timestamptz NOT NULL
);
