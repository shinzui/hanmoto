---
id: 6
slug: associate-mori-projects-and-deliver-publication-events
title: "Associate Mori projects and deliver publication events"
kind: exec-plan
created_at: 2026-11-24T19:07:19Z
intention: "intention_01m87f6xr0eeh8rhc8eehe3tzd"
master_plan: "docs/masterplans/1-bootstrap-the-hanmoto-publication-service.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-24T19:07:19Z
---

# Associate Mori projects and deliver publication events

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A publication can acquire a portable project reference, and authorized downstream consumers can observe publication facts. Publishing an unassociated page continues during a Mori outage. See §§8 and 11 of the [initial specification](../initial-spec.md).

## Progress

- [ ] M1. Association, dissociation and CLI project flags use authorized canonical project identities and preserve publishing during a Mori outage.
- [ ] M2. A restartable worker delivers the versioned public event family with consumer deduplication evidence and bounded payloads.

## Surprises & Discoveries

## Decision Log

## Outcomes & Retrospective

## Context and Orientation

Begin once [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md) delivers the management contract and CLI. Mori owns alias normalization, the publications grammar and its resolver. The owner request is mori://shinzui/mori/okf/improvement-requests/concepts/IR-74. A project reference describes an identity and carries no viewing authority. Hanmoto owns publication state and a project-to-slug projection. An outbox stores messages durably with their source transaction for asynchronous delivery. Consult mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-2, mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3, mori://shinzui/keiro-runtime-patterns/docs/messaging-integration-events and mori://shinzui/keiro-runtime-patterns/docs/messaging-outbox. No local ADR existed at creation.

## Plan of Work

M1. Add associate and dissociate commands to the Publication workspace member, with a canonical project identity plus a unique slug per project enforced durably under concurrency. Resolve aliases through Mori, require authority over the publication and to publish into that project, record actor and source provenance, then update the projection. Never fetch source content from a repository. Extend the typed publish result and CLI --project and --slug. When combined publishing and association encounter a Mori outage, preserve the standalone publish result and report the failed association explicitly, with a retryable association operation. A caller can also publish with neither flag. Return opaque TypeIDs for standalone pages. Produce current and pinned references only through the agreed owner grammar. Supply a lookup or event feed for the Mori resolver using stable identity, viewer URL and explicit withdrawn state.

M2. Define the versioned hanmoto.v1 encodings, redaction rules and Activity Envelope mapping in hanmoto-core/src/Hanmoto/Integration with consumer fixtures. Cover the proposed §11 public facts for creation, retitle, association/dissociation, publish, current, label, withdrawal, share creation/revocation, archive/restore and erase. Keep role audit separate. Add outbox migrations and a Shibuya-supervised publisher in hanmoto-workers. Bind an outbox record to one committed change or consume the durable local commit feed with a transactionally advanced checkpoint. Preserve per-publication order, event identity and retry state. Protect downstream access to titles and share activity. Agree authorized mappings with mori://shinzui/kawa for publication activity and the sharing/follow triggers with mori://shinzui/kizashi. Views and grants are outside the public domain-event stream.

Use mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3 to select the actual cross-context transport at its owner boundary. Where Kafka is the agreed carrier, use the module’s supported broker tooling for local tests and provision the deployed carrier in the final environment. PGMQ is available for internal jobs when its failure semantics are needed. Record the concrete carrier and retry/DLQ behavior before integrating external consumers.

## Concrete Steps

From the root in nix develop, implement two runnable checks against real PostgreSQL and a contract-compatible resolver/consumer fixture, then refresh public schemas.

```bash
just keiro-check
just keiro-scaffold
just keiro-conformance
just keiro-diff
just association-test
just publication-events-test
just openapi
just openapi-check
```

## Validation and Acceptance

Test two aliases converging on one canonical project, a colliding slug, dissociation and a denied association. During Mori outage a standalone publish succeeds and an explicit association fails visibly. A successful resolution still requires a view check. Replay a publish with its original operation key, interrupt event delivery after consumer receipt and restart the worker. The consumer recognizes the same event ID, and a subsequent current change appears in order. Publish share creation and revocation through the actual share command and assert the public consumer receives both attributable facts. Verify event payloads and logs contain no authored bytes, canonical text, grant or guest token. Exercise at least one downstream mapping with consumer-owned contract evidence. Real current/pinned resolution and deployed activity evidence are gated on owner delivery.

## Idempotence and Recovery

Retry association separately after a partial result. Persist outbox checkpoints and use stable event IDs at consumers to replay previously delivered messages safely. Use test namespaces for broker topics/queues. Record owner incompatibilities against the canonical requests and leave the affected integration gate open.

## Interfaces and Dependencies

The whole child [docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md) is the hard prerequisite to start. The share event proof in M2 additionally requires [docs/plans/5-serve-isolated-revisions-and-revocable-guest-links.md](5-serve-isolated-revisions-and-revocable-guest-links.md) M2. Extend typed routes, CLI options and the aggregate through their existing owners. Register the worker under hanmoto-workers and the migration under hanmoto-migrations. mori://shinzui/mori/masterplans/21-support-mori-uris-for-extension-entities describes the table-driven reference grammar. Its filename and frontmatter were verified in the producer checkout on 2026-11-24 and the local Mori registry did not resolve the handle. mori://shinzui/kikan/docs/cross-cutting-contracts owns shared reference and activity contracts. Stable identities and digest-based provenance also support future discussion without adding a comment service.
