---
type: Improvement Request
title: "Resolve a publication reference under the caller's own authority"
description: "Let a person's bearer map a Mori publication reference to its publication, answering only for publications that person may read and answering a hidden publication exactly as an unknown one, so a service acting for that person needs no indexer credential."
timestamp: "2026-12-07T17:12:00Z"
generated:
  by: claude-code/claude-opus-5-5
  at: "2026-12-07T17:12:00Z"
requestId: IR-4
status: proposed
origin: mori://shinzui/shiori
acceptanceCriteria:
  - id: AC-1
    statement: "A principal that may read an associated publication can map its Mori publication reference (project and slug, optionally a revision) to the publication identifier with its own bearer token, without the indexer relation."
    verification: "Call the mapping with a Shomei token for a member of the publication and receive the same publication identifier the indexer receives from `GET /v1/associations/resolve`."
  - id: AC-2
    statement: "A publication the principal cannot read, an unknown slug, an unknown project, and an erased publication give one answer, with the same status and body."
    verification: "Map a hidden publication, an unknown slug, an unknown project and an erased publication with the same principal and compare the responses byte for byte."
  - id: AC-3
    statement: "A guest share link grants no mapping, and the indexer route keeps its current behavior."
    verification: "A guest share holder receives the AC-2 answer; the existing indexer tests still pass unchanged."
links:
  - mori://shinzui/shiori/plans/5-resolve-targets-through-their-owners
---

# Resolve a publication reference under the caller's own authority

## Context

Shiori (`mori://shinzui/shiori`) stores a person's private marks on resources other services
own. Before it stores a mark it asks the resource's owner, with the person's own bearer token,
whether that person may see the resource, and stores the owner's canonical reference. A
person who may not see a resource and a resource that does not exist must give the same
answer, so Shiori cannot be used to learn that something hidden exists.

A publication associated with a Mori project is referenced as
`mori://<namespace>/<project>/publications/<slug>`, optionally pinned with
`/revisions/<n>`. To check one, Shiori needs the publication identifier for that project and
slug, then reads `GET /v1/publications/{publication}` under the person's bearer, which is
what decides visibility.

## Gap

Checked at `480eddf`: the only route that maps a project and slug to a publication is
`GET /v1/associations/resolve`, and `hanmoto-server/src/Hanmoto/Indexing/Handler.hs`
authorizes it with `Auth.Index` on the deployment policy. A person's bearer is refused. The
publication listing (`GET /v1/publications`) filters by status, relation and a free-text `q`,
not by association, so it cannot answer the question exactly.

Shiori therefore calls the resolver with a configured indexer credential and uses the
person's bearer only for the second read. The indexer relation grants nothing on any
publication, so this is safe, but it makes every Shiori deployment hold a Hanmoto service
credential it would not otherwise need, and the mapping read is not made under the authority
of the person it serves.

## Requested change

Offer the mapping to a principal under its own authority: either admit a principal to
`GET /v1/associations/resolve` and answer only for publications it may read, or add a
principal route with the same inputs. Decide visibility as the publication detail route does,
and answer a hidden publication exactly as an unknown association (AC-2). A pinned revision
may be validated or ignored, as long as a withdrawn revision of a readable publication is
distinguishable only to a reader.

When this is delivered, Shiori drops its indexer credential and makes both reads with the
person's bearer.

## Out of scope

- Standalone publications, which have no Mori project and no reference scheme until Kikan
  decides one (Hanmoto's specification section 12).
- Batch mapping. Shiori resolves one target per mark command.
