---
type: Improvement Request
title: "Name the publication's canonical reference in current-revision facts"
description: "Carry the unpinned Mori association reference that is current at commit time on every fact that makes a revision current, so consumers can route a change to the people who follow that reference without calling Hanmoto."
timestamp: "2026-12-07T23:46:37Z"
generated:
  by: claude-code/claude-opus-5-5
  at: "2026-12-07T23:46:37Z"
requestId: IR-5
status: proposed
origin: mori://shinzui/kizashi
acceptanceCriteria:
  - id: AC-1
    statement: "Every hanmoto.v1 fact that makes a revision current for an associated publication carries the unpinned association reference that was current when the fact was committed."
    verification: "Associate a publication, make a revision current through `CurrentRevisionChanged` and through a publish with `setCurrent`, and observe the same unpinned `mori://<namespace>/<project>/publications/<slug>` reference on both facts on Kafka and on `GET /v1/events`."
  - id: AC-2
    statement: "The reference follows the association at commit time: after a slug move it names the new slug, after dissociation it is absent, and an unassociated publication's fact carries no reference."
    verification: "Move the slug, then make another revision current, then dissociate and make a third revision current. The three facts carry the old slug, the new slug and no reference respectively, and the producer fixture shows each shape."
  - id: AC-3
    statement: "Consumers can tell, from the facts alone, which ones change the current revision, so each logical transition is counted once."
    verification: "A publish that leaves current untouched, a publish with `setCurrent`, an explicit switch and a switch back to a former revision are documented in the user guide and fixture with whether each one changes current."
links:
  - mori://shinzui/kizashi/plans/63-route-resource-changes-to-shiori-followers
  - mori://shinzui/kikan/okf/use-cases/concepts/UC-47
---

# Name the publication's canonical reference in current-revision facts

## Context

A person follows a publication in `mori://shinzui/shiori`. Shiori stores the follow against the
publication's canonical, unpinned reference, such as
`mori://acme/manual/publications/briefing`, which it obtained from Hanmoto under that person's
authority. When a new revision becomes current, `mori://shinzui/kizashi` notifies the followers.
Kikan recorded this division in ADR 0008 of `mori://shinzui/kikan`
(`docs/adr/0008-keep-resource-follows-in-shiori-and-route-them-in-kizashi.md`, artifact-level URI
pending). Section 11 of `mori://shinzui/hanmoto/docs/initial-spec` already expects Kizashi to
notify a principal "when a publication they follow gets a new current revision".

Kizashi learns of the change from Kawa's normalized activity, not from `hanmoto.publications.v1`
directly. The mapping is requested from Kawa in
`mori://shinzui/kawa/okf/improvement-requests/concepts/IR-12`. To ask Shiori who follows the
publication, Kizashi needs the same canonical reference Shiori stored.

## Gap

`CurrentRevisionChanged` and `RevisionPublished` carry the publication, revision ID and sequence,
but no project or slug (`mori://shinzui/hanmoto/okf/user-documentation/concepts/DOC-3`). Without
the reference, every consumer would have to call Hanmoto after the fact, with an indexer
credential, and would then race against a slug move or dissociation that happened in between.
Hanmoto knows the association in the same transaction that changes current, so only Hanmoto can
name it without that race.

## Requested change

Add the publication's unpinned association reference, as stored at commit time, to every fact
that makes a revision current. Use the field name and form that the association feed already
uses (`moriUri`). Leave the field out when the publication is unassociated. Document which facts
change current. In particular, cover `RevisionPublished` with and without `setCurrent`, so that
Kawa maps each logical transition to exactly one activity. Update the producer fixture. Existing
consumers must keep decoding the facts, so the field is additive within `hanmoto.v1`.

## Out of scope

Kizashi does not need titles, revision content, view grants or any reader list. Visibility is
checked separately against Kikan-En (`POST /v1/hanmoto/check`). Unassociated publications cannot
be followed until the reference scheme for them is settled (section 12 of the initial
specification), so they need no reference here.
