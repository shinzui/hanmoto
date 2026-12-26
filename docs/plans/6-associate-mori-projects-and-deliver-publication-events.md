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
  revisions:
    - model: "claude-opus-5-5"
      harness: "claude-code"
      at: 2026-11-28T05:39:21Z
      mode: "update"
      note: "Drop Kikan gate; add Mori feed and resolver milestone; renumber events to M3"
    - model: "claude-opus-5-5"
      harness: "claude-code"
      at: 2026-11-28T20:43:12Z
      mode: "implement"
      note: "Implement and verify M1 project association, the Mori adapter and the stored discussion lookup"
    - model: "claude-opus-5-5"
      harness: "claude-code"
      at: 2026-12-13T06:56:39Z
      mode: "update"
      note: "Record Mori's delivery of IR-74 under its plan 353 and leave IR-75 as the Labs binding gate"
    - model: "claude-opus-5-6"
      harness: "claude-code"
      at: 2026-12-26T00:59:02Z
      mode: "update"
      note: "Record IR-75 delivery and the Labs binding to Mori"
---

# Associate Mori projects and deliver publication events

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A publication can be associated with a Mori project and get a portable reference such as
`mori://shinzui/kikan/publications/cross-team-initiatives/revisions/3`. Mori can keep its own
index of those associations current and resolve the reference without asking Hanmoto for
viewing authority. Authorized downstream consumers can observe publication facts. Publishing
an unassociated page continues during a Mori outage. See §§8 and 11 of the
[initial specification](../initial-spec.md).

After M1, `hanmoto publish ./report --project mori://shinzui/kikan --slug cross-team-initiatives`
prints a `moriUri`, and the discussion-source routes stop answering `reference_unavailable`
for associated publications. After M2, a Mori indexer principal can page every association and
resolve any pinned revision to a revision ID, a withdrawn result or an unknown result. After
M3, consumers receive the versioned `hanmoto.v1` event family.

## Progress

- [x] M1. Association, dissociation and CLI project flags use canonical project identities from
  Mori, enforce one slug per project under concurrency, preserve publishing during a Mori
  outage, populate `moriUri`, and back the production discussion association lookup.
  Completed 2026-11-28. `just association-test` passed on real PostgreSQL with a fixture
  authority and fixture Mori: alias convergence, two colliding spellings refused, five
  concurrent races with one winner each, agent association as editor, editor move and
  dissociation denied, manager move and dissociation, a publish during a Mori outage with a
  visible `reference_unavailable` failure and recovery by repeating the publish or by the
  reported key, `moriUri` only for associated publications, the stored discussion lookup with a
  view check, rebuild, activity and erasure, and the same flows through the packaged `hanmoto`
  CLI. With `HANMOTO_TEST_MORI_URL=http://127.0.0.1:8780`, the live Mori API normalized
  `mori://shinzui/kikan`, returned unknown for an unregistered project and rejected a doc
  reference. The En acceptance test passed against mori://shinzui/en at commit
  `93b4bce3f59d8feb95b7e0d16fe6bab8ff40c0ec` with the updated schema, granting
  `can_publish_into` on `project:fixture/kikan` to a direct and a team publisher. All 14 Cabal
  suites, `just keiro-conformance`, `just openapi-check` and `just docs-check` passed.
- [x] M2. A least-privilege Mori indexer can page association facts with a change cursor and
  resolve a publication URI's current or pinned revision with distinct withdrawn, unknown and
  unavailable outcomes. A consumer contract fixture covers IR-74's resolver needs.
  Completed 2026-11-28. `just mori-feed-test` passed on real PostgreSQL. An `indexer` principal
  walked five entries in pages of two, replayed them identically, resumed from its end cursor to
  only a later association, and saw a revision move, a dissociation tombstone and an erasure
  tombstone without project or slug. A withdrawal of a non-current revision added no entry.
  Resolution returned current, a pinned current revision, `withdrawn` for the withdrawn first
  revision while the second was current, and `unknown` for a missing pin, a dissociated slug and
  an erased publication. The indexer was denied detail, view grants, history, retitle,
  association, dissociation and shares, and saw an empty catalog. The owner was denied the
  feed and resolver. The served responses matched
  [the consumer fixture](../../tests/fixtures/mori-association-feed/v1.json). The En
  acceptance test passed against mori://shinzui/en at commit
  `93b4bce3f59d8feb95b7e0d16fe6bab8ff40c0ec`: `can_index` held for the indexer and not for an
  agent publisher or a deployment administrator. All 15 Cabal suites and `just openapi-check`
  passed.
- [ ] M3. A restartable worker delivers the versioned public event family with consumer
  deduplication evidence and bounded payloads.
  Producer side completed 2026-11-28. `just publication-events-test` passed against the shared
  Redpanda v26.2.1 on `127.0.0.1:9092` under a unique topic prefix. A publish replayed with its
  original key added no outbox row. The broker received a batch whose worker then reported
  every row failed, as if it died after receipt; a restarted publisher resent the same message
  IDs and payloads. Deduplicated on `keiro-message-id`, the consumer saw `PublicationCreated`,
  `RevisionPublished`, `PublicationProjectAssociated`, `ShareLinkCreated`, `ShareLinkRevoked`, a
  second `RevisionPublished` and `CurrentRevisionChanged`, in order, keyed by publication and
  attributed to the owner. No payload or header held the authored text, title, share note,
  guest token or view-grant token. The share facts match
  [the producer fixture](../../tests/fixtures/hanmoto-v1/share-link-facts.json). The
  Nix-built `hanmoto-worker` links librdkafka 2.15.0, started under Shibuya supervision against
  a migrated database and drained on interrupt. All 16 Cabal suites passed in the Kafka-enabled
  shell. Later on 2026-11-28 the facts moved to a commit-ordered `hanmoto.public_facts` log that
  `GET /v1/events` serves to an `event_reader` principal, and the worker relays the log into the
  outbox. `just events-feed-test` showed no outbox row without a worker, the eight facts of a
  scenario in commit order across two-entry pages, an identical replay, resumption after the end
  cursor, the type filter, erasure leaving only `PublicationErased`, denial for the owner and
  the indexer, no confidential text, and retention stopping at the relay checkpoint. The Kafka
  test then relayed five facts into an empty outbox, and the HTTP feed listed the same message
  IDs and payloads as the deduplicated Kafka deliveries. En at commit
  `93b4bce3f59d8feb95b7e0d16fe6bab8ff40c0ec` granted `can_read_events` only to the event reader.
  Open: consumer-owned mapping evidence from Kawa under
  mori://shinzui/kawa/okf/improvement-requests/concepts/IR-7 (proposed), the Kizashi trigger
  agreement, and the deployed Nagare broker and worker, which belong to
  [Plan 7](7-deploy-hanmoto-and-prove-the-publication-use-cases.md).

## Surprises & Discoveries

- 2026-11-27. Mori already answers `GET /v1/refs/resolve` for a project URI with the canonical
  project identity and an `aliasOf` field (`mori-api/src/Mori/Modules/Refs/Dto.hs` in
  `mori://shinzui/mori`). Association can normalize project aliases through that route today.
  It does not need to wait for the `publications` kind.
- 2026-11-27. The standalone server passes `const (pure AssociationUnavailable)` as
  `publicationAssociation` in `hanmoto-server/app/Standalone.hs`. This is why
  [Plan 8](8-serve-authorized-publication-descriptors-and-resolve-discussion-passages.md)
  discussion routes return `reference_unavailable` in the packaged service. M1's association
  projection is the missing production lookup.

- 2026-11-28. No project in the local Mori registry declares an alias, so the live check covers
  canonical, unknown and non-project results. Alias convergence is covered by the fixture and
  by decoding Mori's `alias_of` reply shape in `resolutionFromReply`.
- 2026-11-28. The `openapi3` validator checks a value inside the nullable `anyOf` wrapper
  against the wrapper itself, so populated nested association objects are validated as their
  own components. See [FRIC-20](../friction-log/20-the-openapi3-validator-rejects-populated-nullable-object-properties.md).

- 2026-11-28. Keiro 0.22 resolves Shibuya 0.12, while the Danwa reference publisher and the
  outbox guide target Keiro 0.26 and Shibuya 0.13. The worker uses the 0.12 adapter and runs under
  `runTracingNoop`. See [FRIC-21](../friction-log/21-the-outbox-reference-publisher-targets-a-newer-shibuya-than-keiro-0-22-resolves.md).
- 2026-11-28. Reconfiguring `nix-haskell-flake` to enable `nix.kafka` reported every managed file
  as a conflict although none had changed. `--force` on a clean tree changed only
  `nix/haskell.nix`. See [FRIC-22](../friction-log/22-reconfiguring-a-dependency-applied-seihou-module-reports-every-managed-file-as-a-conflict.md).
- 2026-11-29. The shared Labs registry (Mori `git-1d21cafd9c36eb530cb79e0844df4725551077f2`,
  run by mori://tan/tan-ng-labs) answers `GET /v1/refs/resolve` with the reply `bindMori`
  expects, but only to the operator token or a principal with registry `administer`. Mori's
  principal allow-list omits the route, and its resolver does not filter by visibility. Either
  credential could write to the registry, so Labs leaves `HANMOTO_MORI_URL` unset.
  mori://shinzui/mori/okf/improvement-requests/concepts/IR-75 (proposed) asks for a
  visibility-scoped resolver for read principals. The registry also lacks several projects
  callers would associate, including mori://shinzui/hanmoto and mori://shinzui/kikan.
- 2026-12-25. The entry above no longer holds. IR-75 was completed in mori://shinzui/mori commit
  `c9b2125f`, and Labs now runs `1c30b700`, where a principal with only `read` resolves projects.
  `nagare/Config.hs` accepts `HANMOTO_NAGARE_MORI_URL`, and Labs sets it with a bearer of the
  read-only principal `hanmoto-labs`. The binding is
  mori://tan/tan-ng-labs/plans/49-deploy-the-latest-mori-registry-and-mori-ui-to-labs-with-hanmoto-publications.
- 2026-12-12. Mori delivered IR-74 on 2026-11-30 under
  mori://shinzui/mori/plans/353-resolve-hanmoto-publications-and-pinned-revisions-through-mori
  (Mori commit `498f4b2a`). Mori now parses `publications` URIs, consumes this plan's M2 feed
  into its own association index, and resolves current and pinned revisions through the M2
  resolver in its CLI, HTTP API, `validate --check-refs` and client. Its public scenario ran
  against [the consumer fixture](../../tests/fixtures/mori-association-feed/v1.json). IR-74's
  own status field still read `proposed` when this was found.

## Decision Log

- 2026-11-27. Start this plan when the standalone management binding from Plan 4 is complete,
  without waiting for the Kikan binding. Association is optional and must survive a Mori outage.
  The Kikan work (forwarded En proofs, Meibo owner lookup, member viewer) concerns identity and
  directory, not projects. The MasterPlan previously held this plan for "the complete
  management binding, including Kikan", which had no technical basis.
- 2026-11-27. Feed Mori first through a pull API over the PostgreSQL association projection
  (M2). Add `hanmoto.v1` association events in M3 as a second carrier. The publication catalog
  and Relay paging already exist ([ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)),
  and IR-74 lets Mori choose either source. This keeps Mori's work unblocked by the
  outbox and transport decision.
- 2026-11-27. Give Mori an `indexer` relation on `publication_policy:hanmoto` with a
  `can_index` permission. It grants only the association feed and revision resolution. It does
  not grant view, history, manage or share. The existing administrator catalog cannot serve
  this purpose because `administrator` inherits manage, erase and share authority
  ([ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md)).
- 2026-11-27. The association feed carries identity facts only: publication ID, canonical
  project, slug, association state, lifecycle status, current revision ID and sequence, and the
  grant-free viewer URL. It omits title, description, owner and share facts. Mori does not
  need them to resolve a reference, and omitting them keeps erasure simple.
- 2026-11-27. Authorize association with `can_publish` on the publication and
  `can_publish_into` on a new standalone En `project` object. An agent publishes as an editor,
  so requiring `can_manage` would stop an agent from associating its own explainer, which is
  the primary use case in `mori://shinzui/kikan/okf/use-cases/concepts/UC-42`. Changing the
  project or slug of an associated publication, or dissociating it, requires `can_manage`. In
  the Kikan deployment Kikan-En owns the project object; this plan does not settle parent-role
  inheritance from projects.

- 2026-11-28. Keep the project and slug out of the event stream. `PublicationAssociated` and
  `PublicationDissociated` carry the actor and time; `hanmoto.publication_associations` holds the
  canonical project and slug, is written in the event transaction, and is deleted on erasure.
  `(project, slug)` is its primary key, and the commit claims the slug with `ON CONFLICT DO
  NOTHING`, so a lost race rolls back as `slug_taken`. M2 must therefore keep its own change
  record to report dissociation and erasure tombstones. See
  [ADR 015](../adr/015-associate-publications-with-canonical-mori-projects.md).
- 2026-11-28. The association command carries the association the caller was authorized
  against and fails with `association_changed` if it moved, so an editor's first association
  cannot silently become a move. The intent fingerprint omits that precondition so a retry after
  success replays the receipt.
- 2026-11-28. A combined publish associates after the revision commits, under an operation key
  derived from the publish key, and reports a failure as `associationFailure` with that key. The
  CLI prints the result and exits 1. Repeating the publish with its key, or `PUT /association`
  with the reported key, completes it.
- 2026-11-28. Serve the feed from an append-only `hanmoto.association_changes` record written in
  each event transaction, not from the current association table, so tombstones and current
  revision changes are visible and replay is stable. Inserts take a transaction advisory lock,
  so identity positions follow commit order and a resumed reader cannot skip a late commit.
  Erasure deletes the publication's earlier entries and leaves one tombstone without project or
  slug. Resolution answers 200 with a `resolved`, `withdrawn` or `unknown` status, and storage
  failures remain 503 problems. See
  [ADR 016](../adr/016-feed-project-indexes-from-a-commit-ordered-association-log.md).
- 2026-11-28. Accept slugs of lowercase ASCII letters and digits joined by single hyphens, up to
  96 characters. IR-74 does not yet fix a slug grammar, and this is a subset of any segment Mori
  can render. A standalone deployment without `HANMOTO_MORI_URL` publishes normally and answers
  association requests with `reference_unavailable`.

- 2026-11-28. Carry `hanmoto.v1` on Kafka through the Keiro outbox, as
  mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3 prescribes, with Redpanda as the
  local and Nagare broker. Enqueue publication facts in their event transaction under the frozen
  producer `(hanmoto, hanmoto.publication-facts, hanmoto)`, and share facts in their share-fact
  transaction under a UUIDv5 of share and kind. Publish with a Shibuya-supervised
  `hanmoto-worker` using per-key head-of-line ordering, 10 attempts, a 2-second backoff and dead
  rows kept in `keiro.keiro_outbox`, with no Kafka dead-letter topic. Payloads exclude every
  erasable or credential value. Use the shared machine Redpanda with unique topic prefixes for
  tests rather than a private cluster. See
  [ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md).

- 2026-11-28. Make the fact log the single record and Kafka an optional relay, rather than gating
  the in-transaction outbox enqueue with an API setting. The relay copies one fact per
  transaction from a checkpoint, so Keiro's per-key claim, which orders by transaction start and
  then outbox ID, keeps per-publication order. Without the worker nothing writes the outbox, and
  no setting can enable enqueue without a worker. `GET /v1/events` serves the log under a new
  `event_reader` relation. See
  [ADR 018](../adr/018-serve-facts-from-a-commit-ordered-log-and-relay-them-to-kafka.md).

## Outcomes & Retrospective

## Context and Orientation

Plan 4 ([docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md))
delivered the standalone management contract and CLI, which this plan extends. A *project
reference* describes an identity and carries no viewing authority. An *association* links one
publication to one canonical Mori project identity, such as `mori://shinzui/kikan`, and a slug
unique within that project. A *canonical* identity is the one Mori reports after following
aliases. An *outbox* stores messages durably with their source transaction for asynchronous
delivery.

### What each side owns

Hanmoto owns association state, its projection, the slug uniqueness rule, authorization to
associate, and the facts Mori reads. Mori owns project identity, alias normalization, the
`publications` URI grammar, its resolver, its own association index, and CLI output. The owner
request is `mori://shinzui/mori/okf/improvement-requests/concepts/IR-74`. It was delivered on
2026-11-30 by
`mori://shinzui/mori/plans/353-resolve-hanmoto-publications-and-pinned-revisions-through-mori`,
on top of the grammar from
`mori://shinzui/mori/masterplans/21-support-mori-uris-for-extension-entities`.

What Mori needs from Hanmoto, mapped to IR-74's acceptance criteria:

| Need | IR-74 | Delivered in |
| --- | --- | --- |
| Association facts for every associated publication: ID, canonical project, slug, state, lifecycle | AC-2 | M1 projection, M2 feed |
| A way to keep the index current after association, dissociation, slug change and erasure | AC-2 | M2 change cursor, M3 events |
| The grant-free viewer URL for current and for a pinned revision | AC-3 | M2 |
| Pinned revision resolution with an explicit withdrawn result, never a substitute revision | AC-6 | M2 |
| Unknown and unavailable kept distinct | AC-6 | M2 |
| A credential with read access to these facts and nothing more | AC-2, AC-3 | M2 `indexer` relation |

What Hanmoto needs from Mori: alias normalization (IR-74 AC-4), which `GET /v1/refs/resolve`
already provides for project URIs, and the `publications` grammar that Hanmoto follows when
it renders `moriUri`. Hanmoto renders the URI string itself; it never calls Mori to read a
reference.

Out of scope: unassociated publications keep opaque `pub_…` TypeIDs, and a C1 reference scheme
for them is a Kikan contract decision. Listing publications in `mori registry show` belongs to
Mori. Project-parent role inheritance, Kikan-En adoption, and Danwa thread creation are tracked
elsewhere.

### Files

The publication aggregate and generated domain live under `hanmoto-core/src/Hanmoto/Publication/`.
The catalog is `hanmoto-core/src/Hanmoto/Publication/Catalog.hs`. Management routes are in
`hanmoto-api/src/Hanmoto/Api/Publication.hs`, with `PublishResult.moriUri` already declared;
`hanmoto-server/src/Hanmoto/Server/Management.hs` currently sets it to `Nothing`. The trusted
discussion lookup is `Management.publicationAssociation`, returning `AssociationLookup`
(`AssociationUnavailable`, `AssociationMissing`, `Associated canonical`). The En schema is
`config/publication.en`, and the En adapter is `hanmoto-server/src/Hanmoto/Server/En.hs`.
Policy-link reconciliation is `hanmoto-server/src/Hanmoto/Server/PolicyLinks.hs`. Migrations
are under `hanmoto-migrations/migrations/application/`. The CLI is `hanmoto-client/app/Main.hs`.

Consult mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-2,
mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3,
mori://shinzui/keiro-runtime-patterns/docs/messaging-integration-events and
mori://shinzui/keiro-runtime-patterns/docs/messaging-outbox for M3. Local ADRs that apply:
[ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) for committing projections
with events, [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md)
for policy relations, [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)
for paging, and [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md)
for erasable activity.

## Plan of Work

M1. Add associate and dissociate commands to the Publication workspace member. Store a
canonical project identity and a slug, and enforce one slug per project durably under
concurrency with a unique index in the association projection. Behind a `MoriProjects` port,
normalize the caller's project reference through Mori's `GET /v1/refs/resolve`. Treat an
`aliasOf` result as its canonical identity, a not-found result as an unknown project, and a
transport failure as unavailable. Provide a fixture adapter for tests. Add an `object project`
with a `publisher` relation and a `can_publish_into` permission to `config/publication.en`,
deriving the En object ID from the canonical identity. Confirm that En's object-ID grammar
accepts the chosen encoding. Apply the authorization rules from the Decision Log and record the
actor and source provenance. Write the projection, the catalog fields and the activity entry
in the event's transaction. Erasure removes the association. Extend `PublishResult` and the CLI
with `--project` and `--slug`. When a combined publish and association meets a Mori outage,
return the successful publish with an explicit association failure and a retryable operation
key. Populate `moriUri` only for associated publications, following the IR-74 grammar. Replace
the standalone `publicationAssociation` stub with a lookup over the projection.

M2. Add `can_index` to `publication_policy` and an `indexer` relation accepting `agent` and
`person`. Serve `GET /v1/associations`, which pages association facts in
recorded-change order with an opaque cursor that resumes after the last change seen. Return
dissociated and erased entries as tombstones so the index can remove them. Serve
`GET /v1/associations/resolve?project=…&slug=…[&revision=n]`, which returns the publication
ID, the concrete revision ID and sequence, and the grant-free viewer URL. It returns `withdrawn`
for a withdrawn pin without falling back to current, `unknown` for no matching association or
revision, and a 503 problem when storage is unavailable. Both routes require `can_index` and
return no title, description, owner or share facts. Publish a JSON consumer fixture for Mori's
IR-74 tests and refresh the OpenAPI document and typed client.

M3. Define the versioned hanmoto.v1 encodings, redaction rules and Activity Envelope mapping in
hanmoto-core/src/Hanmoto/Integration with consumer fixtures. Cover the proposed §11 public facts
for creation, retitle, association/dissociation, publish, current, label, withdrawal, share
creation/revocation, archive/restore and erase. Keep role audit separate. Add outbox migrations
and a Shibuya-supervised publisher in hanmoto-workers. Bind an outbox record to one committed
change or consume the durable local commit feed with a transactionally advanced checkpoint.
Preserve per-publication order, event identity and retry state. Protect downstream access to
titles and share activity. Agree authorized mappings with mori://shinzui/kawa for publication
activity and the sharing/follow triggers with mori://shinzui/kizashi. Views and grants are
outside the public domain-event stream. Mori may switch from polling the M2 feed to consuming
association events; the M2 routes stay supported.

Use mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-3 to select the actual
cross-context transport at its owner boundary. Where Kafka is the agreed carrier, use the
module's supported broker tooling for local tests and provision the deployed carrier in the
final environment. PGMQ is available for internal jobs when its failure semantics are needed.
Record the concrete carrier and retry/DLQ behavior before integrating external consumers.

## Concrete Steps

From the root in nix develop, implement runnable checks against real PostgreSQL, a real En,
and a contract-compatible Mori resolver fixture, then refresh public schemas.

```bash
just keiro-check
just keiro-scaffold
just keiro-conformance
just keiro-diff
just association-test
just mori-feed-test
just publication-events-test
just openapi
just openapi-check
```

`association-test`, `mori-feed-test` and `publication-events-test` are new recipes this plan
adds to the `justfile`.

## Validation and Acceptance

M1. Two aliases converge on one canonical project, a colliding slug is refused, and two
concurrent associations of one slug produce one winner. An agent with `can_publish` and
`can_publish_into` associates its publication. An editor's attempt to move or dissociate it is
denied, and a manager's succeeds. During a Mori outage a standalone publish succeeds, and an
explicit association fails visibly, then succeeds on retry with the same operation key.
`moriUri` appears only for associated publications. The discussion-source routes accept the
associated canonical reference and still answer `reference_mismatch` or `reference_missing`
for others, and successful resolution still requires a view check.

M2. A principal with only `indexer` pages associations across two pages, resumes from its
cursor after a new association, and sees dissociation and erasure as tombstones. The same
principal is denied view grants, history, the catalog's titles and every mutation. Resolution
returns the current revision, a pinned revision, `withdrawn` for a pin withdrawn while
current points elsewhere, and `unknown` for an unassociated slug. The consumer fixture matches
the served responses.

M3. Replay a publish with its original operation key, interrupt event delivery after consumer
receipt and restart the worker. The consumer recognizes the same event ID, and a subsequent
current change appears in order. Publish share creation and revocation through the actual share
command and assert the public consumer receives both attributable facts. Verify event payloads
and logs contain no authored bytes, canonical text, grant or guest token. Exercise at least one
downstream mapping with consumer-owned contract evidence.

Real Mori resolution of a `publications` URI was gated on IR-74, which Mori delivered on
2026-11-30. Deployed activity evidence is gated on the Kawa mapping.

## Idempotence and Recovery

Retry association separately after a partial result. The M2 cursor is resumable, and replaying
from an older cursor returns the same facts in the same order. Persist outbox checkpoints and
use stable event IDs at consumers to replay previously delivered messages safely. Use test
namespaces for broker topics and queues. Load the updated En schema before deploying a build
that checks `can_publish_into` or `can_index`. Record owner incompatibilities against the
canonical requests and leave the affected integration gate open.

## Interfaces and Dependencies

Plan 4 is the hard prerequisite to start. The share event proof in M3 additionally requires
[docs/plans/5-serve-isolated-revisions-and-revocable-guest-links.md](5-serve-isolated-revisions-and-revocable-guest-links.md) M2,
which is complete. No Kikan deliverable is a prerequisite. Extend typed routes, CLI options and
the aggregate through their existing owners. Register the worker under hanmoto-workers and the
migrations under hanmoto-migrations.

Mori interfaces: `GET /v1/refs/resolve` for project normalization (available now to the
operator; a narrow read credential awaits
mori://shinzui/mori/okf/improvement-requests/concepts/IR-75), and
`mori://shinzui/mori/okf/improvement-requests/concepts/IR-74` for the `publications` kind,
Mori's index and its resolver (delivered 2026-11-30 by
mori://shinzui/mori/plans/353-resolve-hanmoto-publications-and-pinned-revisions-through-mori).
mori://shinzui/mori/masterplans/21-support-mori-uris-for-extension-entities provides the
table-driven grammar IR-74 builds on. mori://shinzui/kikan/docs/cross-cutting-contracts owns
shared reference and activity contracts. Stable identities and digest-based provenance also
support future discussion without adding a comment service.

Revision note, 2026-11-27: Removed the Kikan prerequisite. Split association (M1) from a new
Mori-facing feed and resolver (M2), and renumbered event delivery to M3. Recorded what Mori
needs from Hanmoto against IR-74's criteria, the indexer relation, the feed's field limits,
and the association authorization rule. M1 now also replaces the standalone discussion lookup
stub.

Revision note, 2026-12-12: Recorded that Mori delivered IR-74 under its plan 353 on 2026-11-30.
Mori's resolution of `publications` URIs no longer gates this plan. Binding the Labs deployment
to Mori still waits on IR-75.

Revision note, 2026-12-25: Recorded that IR-75 is delivered and that Labs binds Hanmoto to its Mori
registry, which supersedes the 2026-11-29 discovery.
