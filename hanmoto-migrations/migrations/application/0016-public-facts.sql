-- The hanmoto.v1 facts in commit order. Writers hold a transaction advisory
-- lock while inserting, so positions follow commit order and a reader resuming
-- after a position never skips a later commit. The HTTP event feed reads this
-- log, and the optional Kafka worker relays it into keiro.keiro_outbox from the
-- relay checkpoint. Erasure deletes a publication's earlier facts and keeps the
-- PublicationErased fact.
CREATE TABLE hanmoto.public_facts (
    position bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    message_id text NOT NULL UNIQUE,
    outbox_id uuid NOT NULL UNIQUE,
    publication_id text NOT NULL,
    event_type text NOT NULL,
    schema_version integer NOT NULL,
    source_event_id uuid,
    source_global_position bigint,
    occurred_at timestamptz NOT NULL,
    -- The exact JSON bytes the Kafka carrier publishes.
    payload text NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX public_facts_publication ON hanmoto.public_facts (publication_id);
CREATE INDEX public_facts_type_position ON hanmoto.public_facts (event_type, position);
CREATE INDEX public_facts_recorded ON hanmoto.public_facts (recorded_at);

-- The last fact a relay copied into the outbox.
CREATE TABLE hanmoto.public_fact_relays (
    relay text PRIMARY KEY,
    position bigint NOT NULL
);
