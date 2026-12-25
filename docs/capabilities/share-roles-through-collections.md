---
type: Capability
title: "Share roles through collections"
description: "Group publications under shared roles while preserving individual ownership and direct access."
capabilityId: CAP-9
tags: ["collections", "authorization", "cli"]
generated:
  by: codex-cli/gpt-6.3-astra
  at: "2026-12-25T16:18:00Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-api
  - hanmoto-core
  - hanmoto-server
  - hanmoto-client
interface:
  - "hanmoto collection"
  - "hanmoto roles"
  - "/v1/publications"
  - "/v1/publications/{publication}"
  - "/v1/collections"
  - "/v1/collections/suggestions"
  - "/v1/collections/{collection}"
  - "/v1/collections/{collection}/activity"
  - "/v1/collections/{collection}/owner"
  - "/v1/collections/{collection}/roles"
  - "/v1/collections/{collection}/roles/{role}"
  - "/v1/publications/{publication}/collection"
  - "/v1/publications/{publication}/collection/roles/{role}"
requires:
  - CAP-2
  - CAP-6
evidence:
  - kind: test
    resource: tests/acceptance/interface-workflows.py
    proves: "Exercises inherited access and revocation with real Shomei, En and the content gateway."
  - kind: test
    resource: hanmoto-server/test/EnAcceptance.hs
    proves: "Checks inherited permissions, local ownership and lookup against En."
  - kind: test
    resource: hanmoto-server/test/CliAcceptance.hs
    proves: "Exercises role changes, repeated requests, collection management and publishing from the CLI."
---

# Share roles through collections

Grant a person, team or agent a role once to give them access to current
and future publications in a collection. Publish into a collection or move
an existing publication. Each publication keeps its own owner and direct
roles. Removing it ends inherited access on the next authorization check.
Deleting the collection releases all its publications.

Browse visible collections by title or latest update. Use ranked name
suggestions with `relation=editable` to choose a destination when creating
or moving a publication.

See [Collections](../user/publication-api.md#collections) and
[Build collection screens](../user/build-a-management-interface.md#build-collection-screens).

## Evidence

- [Interface journeys](../../tests/acceptance/interface-workflows.py)
- [En authorization checks](../../hanmoto-server/test/EnAcceptance.hs)
- [CLI acceptance](../../hanmoto-server/test/CliAcceptance.hs)
