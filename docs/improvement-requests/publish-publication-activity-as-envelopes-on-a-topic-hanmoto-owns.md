---
type: Improvement Request
title: "Publish publication activity as envelopes on a topic Hanmoto owns"
description: "Publish share creation, share revocation and current-revision changes as complete activity envelopes on a topic Hanmoto owns, so Kawa records them through a topic binding and holds no mapping of Hanmoto's facts."
timestamp: "2026-12-25T17:29:06Z"
generated:
  by: claude-code/claude-fable-5-2
  at: "2026-12-25T17:29:06Z"
requestId: IR-8
status: proposed
origin: mori://shinzui/kawa
acceptanceCriteria:
  - id: AC-1
    statement: "Hanmoto publishes share creation and share revocation as activity envelopes on a topic it owns, each naming the acting principal, the publication as subject and a stable identity."
    verification: "Create a pinned share and revoke it as a different actor. Observe two messages on the activity topic whose bodies satisfy the envelope rules of `mori://shinzui/kawa/okf/user-documentation/concepts/DOC-10`, with different `source_event_id` values and the two actors. Restart the publisher so both are sent again and observe the same two identities."
  - id: AC-2
    statement: "A change of current revision is published as exactly one activity per logical transition, and carries the unpinned association reference that was current at commit time when the publication is associated."
    verification: "Publish without `setCurrent`, publish with `setCurrent`, switch explicitly and switch back to a former revision. Observe no activity for the first and one for each of the others. Move the slug and change current again: the activity names the new slug. Repeat for an unassociated publication: the activity carries no Mori reference."
  - id: AC-3
    statement: "Every envelope names its publication in a context reference and holds nothing confidential."
    verification: "A producer-owned fixture shows the reference `hanmoto://publication/<publication>` on each envelope. Sentinel values for a title, share note, label name, withdrawal reason, authored bytes, canonical text, guest token and view grant are absent from every message on the activity topic."
  - id: AC-4
    statement: "The `hanmoto.v1` family on `hanmoto.publications.v1` is unchanged."
    verification: "The existing share-fact fixture and `hanmoto-server/test/PublicationEventsTest.hs` pass unmodified, and a fact published before and after this change carries the same source and message ID."
  - id: AC-5
    statement: "Hanmoto documents the permission that governs a publication's management activity and what the activity topic carries when a publication is erased."
    verification: "`mori://shinzui/hanmoto/okf/user-documentation/concepts/DOC-3` names the authorization object type and permission a consumer must check before showing these activities to a reader, and states the erasure behaviour."
links:
  - mori://shinzui/kawa/plans/36-consume-authorized-hanmoto-share-creation-and-revocation-activity
  - mori://shinzui/kawa/okf/improvement-requests/concepts/IR-7
  - mori://shinzui/kawa/okf/improvement-requests/concepts/IR-12
  - mori://shinzui/hanmoto/okf/improvement-requests/concepts/IR-5
  - mori://shinzui/kikan/okf/use-cases/concepts/UC-43
---

# Publish publication activity as envelopes on a topic Hanmoto owns

## Context

Two requests ask Kawa to turn Hanmoto's facts into activities. Hanmoto asked for attributable
share creation and revocation in `mori://shinzui/kawa/okf/improvement-requests/concepts/IR-7`,
which backs the activity part of `mori://shinzui/kikan/okf/use-cases/concepts/UC-43`. Kizashi asked
for one activity per current-revision change in
`mori://shinzui/kawa/okf/improvement-requests/concepts/IR-12`, and
`mori://shinzui/hanmoto/okf/improvement-requests/concepts/IR-5` asks Hanmoto for the reference
that mapping would carry.

On 2026-12-25 Kawa decided that a producer owns the mapping from its own events to activities.
The decision is recorded in `mori://shinzui/kawa` (`docs/adr/producer-owned-activity-mapping.md`,
artifact-level URI pending). Kawa knows each source and no activity type. It holds no decoder,
wire contract or permission rule written for a named producer. Kawa answered both requests with
that split and rewrote
`mori://shinzui/kawa/plans/36-consume-authorized-hanmoto-share-creation-and-revocation-activity`
to it. Kawa's part is a topic binding, held as data, that reads a topic in `envelope` mode: each
message body is a complete activity, and Kawa records what it says.

## Gap

`hanmoto.publications.v1` carries facts, and Kawa cannot record them as they are. A fact's
payload holds business fields at the top level: `publication`, `actor` as text, `occurredAt`,
`share`, `audience`. It has no `verb`, no typed `subject` and no `context_refs`. Kawa's envelope
reader refuses such a body. Its other reading mode derives the activity from the transport, which
would record the service as the actor and the Kafka key as the subject, and lose the person who
created or revoked the share.

Only Hanmoto has the facts an activity needs. It knows whether the actor is a person or an agent,
which facts change the current revision, the association reference in the transaction that changes
it, and which fields are safe to publish. A mapping kept in Kawa would also tie a Kawa release to
every change in the `hanmoto.v1` family.

## Requested change

Publish a second family from the same outbox, on a new topic that Hanmoto owns. This request calls
it `hanmoto.activity.v1`; the name is Hanmoto's choice. Key it by publication ID so one
publication's activities stay in order. Leave `hanmoto.publications.v1`, its source and its message
identities as they are.

Each message is a Keiro integration event whose JSON body is an activity envelope. The rules Kawa
applies are in `mori://shinzui/kawa/okf/user-documentation/concepts/DOC-10`. Kawa needs the
following.

| Part of the message | What it must hold |
| --- | --- |
| Transport source | The alias Kawa binds the topic to. Kawa refuses an envelope whose source differs. This request proposes `shinzui/hanmoto`, in the form the other producers use. The existing family's source `hanmoto` stays, so this is a new producer. |
| Transport schema version | `1`. The binding names it, and a later incompatible envelope raises it. |
| Transport event type | Names the body's verb, either verbatim or in Pascal case, where each capital starts a new dot-separated segment: `ShareCreated` names `share.created`. A verb that contains an underscore, such as `revision.current_changed`, is named verbatim. |
| Body `verb` | `share.created`, `share.revoked` or `revision.current_changed`. Kawa's binding adds the prefix, so it records `hanmoto.share.created`. |
| Body `actor` | The acting principal as `{ "kind", "id" }` in the Meibo directory's kinds: `person` for a person and `agent` for an agent session. The revoking actor may differ from the creator. |
| Body `subject` | `{ "type": "publication", "id": "<publication ID>" }`. |
| Body `occurred_at` | The fact's time, in RFC 3339. |
| Body `source_event_id` | A stable, non-empty string that a replay rebuilds exactly, one per activity. Kawa records one activity per source and `source_event_id`. Without it Kawa falls back to the transport's event identity, so two activities published from one private event would be recorded as one. |
| Body `context_refs` | Always `{ "scheme": "hanmoto://", "ref": "publication/<publication ID>" }`. Kawa will gate reads on this reference. For an associated publication, a change of current revision also carries exactly one reference of the `mori://` scheme, the unpinned association reference as stored at commit time: `{ "scheme": "mori://", "ref": "<namespace>/<project>/publications/<slug>" }`. An unassociated publication's activity carries none. |
| Body `payload` | For a share: share ID, audience, expiry, the pinned revision and the follow-current flag. A pinned share names its revision and a follow-current share names none. For a change of current revision: the revision ID and sequence. |

The envelope keeps the redaction of
[ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md): no title,
description, share note, label name, withdrawal reason, authored bytes, canonical text, view grant
or guest token. Two properties of Kawa make this stricter than for a fact. Kawa stores the whole
body, and it republishes every recorded activity on its outbound `activity.v1` topic to service
consumers, where its read gate does not apply.

Publish one `revision.current_changed` activity per logical transition. A publish that leaves
current untouched produces none. This is the question `IR-5` raises in its third criterion, and
the envelope answers it for activity consumers.

Add a producer-owned fixture for the envelopes beside
`tests/fixtures/hanmoto-v1/share-link-facts.json`: a pinned share and its revocation by a
different actor, a follow-current share, and a change of current revision for an associated and
for an unassociated publication. Kawa copies it into its own test corpus, so its reader is checked
against what Hanmoto actually publishes.

## What Kawa does with it

Kawa binds the topic to the source with a seed file and records each envelope once. Redelivery
records nothing new. No Kawa release is needed for a verb Hanmoto adds later.

Kawa will show these activities only to a reader who currently holds a permission on the
publication, asked of Kikan-En (`mori://shinzui/kikan-en`) when the row is read. Hanmoto's own
`GET /v1/publications/{publication}/activity` requires `can_manage` on the En object
`publication:<publication ID>`, so Kawa plans to require the same. Confirm that this is the right
permission for management activity read outside Hanmoto, or name another, and that the En object
ID is the ID in the context reference. Kawa does not call Hanmoto to authorize a read.

## Erasure

Hanmoto directs consumers to delete what they derived when `PublicationErased` arrives. Kawa's
ledger is append-only, and its outbound topic has already delivered what it recorded. State what
the activity topic carries when a publication is erased, and agree with Kawa how recorded
activities for that publication are disposed of, before either side enables deployed intake. A
read grant that disappears with the publication is not evidence of deletion.

## Relation to IR-5

`IR-5` asks for the association reference on the `hanmoto.v1` facts, because Kawa was expected to
map them. With this request the reference Kizashi needs travels in the envelope. Whether the facts
should carry it as well is for Kizashi and Hanmoto to decide; this request does not depend on it.

## Out of scope

Other consumers keep reading `hanmoto.publications.v1`, and nothing about it changes. Publishing
further verbs, such as a revision being labelled or withdrawn, is Hanmoto's choice and needs no
change in Kawa. Kawa needs no titles, revision content or reader lists. Role changes and ownership
transfers stay in Hanmoto's audit.
