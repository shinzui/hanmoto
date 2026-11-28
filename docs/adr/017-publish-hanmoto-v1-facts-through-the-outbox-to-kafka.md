# ADR 017. Publish hanmoto.v1 facts through the outbox to Kafka

Status accepted, 2026-11-28. The enqueue path is superseded by
[ADR 018](018-serve-facts-from-a-commit-ordered-log-and-relay-them-to-kafka.md).
The contract, identities, redaction and publishing remain.

## Context

Kawa, Kizashi and Mori consume publication facts across bounded contexts.
mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3 selects Kafka for
cross-context event streaming, with Keiro's outbox and pure Kafka codecs. Nagare
provisions a Kafka-compatible Redpanda broker for workloads. Hanmoto keeps
titles, notes, label names, withdrawal reasons and association slugs erasable
([ADR 013](013-project-erasable-publication-activity-with-source-facts.md),
[ADR 015](015-associate-publications-with-canonical-mori-projects.md)), and a
broker cannot erase a delivered message.

## Decision

Publish the `hanmoto.v1` family to the destination `hanmoto.publications.v1`,
keyed by publication ID, from source `hanmoto`. The event types are those of the
initial specification's §11: `PublicationCreated`, `PublicationRetitled`,
`PublicationProjectAssociated`, `PublicationProjectDissociated`,
`RevisionPublished`, `CurrentRevisionChanged`, `RevisionLabelled`,
`RevisionWithdrawn`, `ShareLinkCreated`, `ShareLinkRevoked`,
`PublicationArchived`, `PublicationRestored` and `PublicationErased`. Ownership
transfers and role changes stay in Hanmoto's audit.

Enqueue each publication fact in the transaction that commits its private event,
with `enqueueProducerEventTx` and the frozen producer
`(hanmoto, hanmoto.publication-facts, hanmoto)`, so the message ID derives from
the event ID. Enqueue each share fact in the transaction that records it, under
a UUIDv5 identity derived from the share and fact kind. A replay never mints a new
identity, and a changed mapping for a replayed event rolls the command back.

Payloads carry identities, actor, time and the fact's own scalars: revision IDs,
sequences, the manifest digest, label IDs, share audience, pin and expiry, and,
for associations, the canonical project and slug. They never carry a title,
description, share note, label name, withdrawal reason, authored bytes,
canonical text, view grant or guest token.

Publish with the `hanmoto-worker` executable. It runs Shibuya processors for
publishing (every second), stuck-row recovery and sent-row retention. It uses one
idempotent `hw-kafka-client` producer and per-key head-of-line ordering. Delivery
is at least once. A row is retried 10 times with a 2-second constant backoff and
then becomes dead in `keiro.keiro_outbox` for operator review. There is no Kafka
dead-letter topic. Consumers deduplicate on `(keiro-source, keiro-message-id)`
and keep per-publication order from the key.

## Consequences

Publishing never waits for the broker, and an outage only grows the outbox.
Erasure publishes `PublicationErased`; consumers must delete what they derived
from earlier facts, and retained broker logs still hold earlier association
slugs until their retention expires. Facts from share commands and publication
commands for one publication share a key, but their order is best effort when
they commit concurrently, because Keiro orders rows by transaction start.
Consumers read titles and share details from Hanmoto under their own authority.
Mori may consume association facts or keep polling the
[association feed](016-feed-project-indexes-from-a-commit-ordered-association-log.md).
