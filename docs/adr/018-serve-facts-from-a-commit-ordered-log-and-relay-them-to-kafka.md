# ADR 018. Serve facts from a commit-ordered log and relay them to Kafka

Status accepted, 2026-11-28. Supersedes the enqueue decision of
[ADR 017](017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md).

## Context

ADR 017 enqueued every fact into `keiro.keiro_outbox` in the transaction that
committed it. A deployment that runs no Kafka broker then accumulates outbox rows
forever, because nothing marks them sent or removes them. Some operators want
the facts without running Kafka. The outbox cannot serve them as a feed: sent
rows are garbage-collected, rows carry delivery state, and its order follows
transaction start rather than commit.

## Decision

Append every `hanmoto.v1` fact to `hanmoto.public_facts` in the transaction that
commits it. Store the message ID, outbox ID, source event and exact JSON payload,
and take a transaction advisory lock so positions follow commit order. Erasure
deletes the publication's earlier facts and keeps its `PublicationErased` fact.
Message IDs are unchanged from ADR 017.

Serve the log at `GET /v1/events` as a Relay page in position order, with an
optional `type` filter that rejects unknown types. It needs `can_read_events` on
the deployment policy, granted only by the new `event_reader` relation, which
grants nothing on any publication.

Make Kafka a relay: `hanmoto-worker` copies facts from its `kafka` checkpoint in
`hanmoto.public_fact_relays` into the outbox and advances the checkpoint in the
same transaction, one fact per transaction. Each outbox row's transaction start is
then later than its predecessor's, which is the order Keiro's per-key claim
uses. Publishing, retries and dead rows stay as ADR 017 describes.

Keep facts forever by default. With `HANMOTO_EVENTS_RETENTION_DAYS`, the API
deletes older facts hourly, but never one a relay has not copied.

## Consequences

Running the worker is the gate: without it nothing writes the outbox, and the
HTTP feed still carries every fact. Both carriers share message IDs, so a
consumer can switch carriers and deduplicate across them. Every fact commit
serializes briefly on the log's lock. An erased publication's facts that the
relay had not yet copied never reach Kafka.
