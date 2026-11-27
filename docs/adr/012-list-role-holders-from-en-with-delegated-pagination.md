# ADR 012. List role holders from En with delegated pagination

Status accepted, 2026-11-27.

## Context

Publication managers need the current holders of each role. En stores and
authorizes the relationship tuples described in
[ADR 005](005-gate-management-on-publication-authority.md).

## Decision

Query En once per requested publication role. En applies the relation filter
before paging. Preserve its edge cursors and continuation flags when
translating the subjects into the management response. The requested role
selects only its own relation and excludes publication policy and guest
relationships by construction.

Share link listings use activation time as creation time. Links are eligible
for listing after activation and carry public lifecycle and display fields.
Labels use publication label names and continue to resolve only to available
revisions.

## Consequences

A role read reflects the authoritative En relationships and needs its service
credential. The response reports principal identities. Display names and
avatars are outside the publication service.

The Relay relationship query is described by mori://shinzui/en.
