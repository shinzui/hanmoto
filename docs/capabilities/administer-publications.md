---
type: Capability
title: "Administer publications"
description: "List and administer publications across the deployment through the inherited En policy."
capabilityId: CAP-7
tags: ["administration", "authorization", "activity"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-27T15:00:00Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-api
  - hanmoto-server
interface:
  - "/v1/session"
  - "/v1/admin/publications"
  - "/v1/admin/administrators"
  - "/v1/publications/{publication}/owner"
  - "/v1/publications/{publication}/revisions/{revision}/view-grant"
  - "/v1/publications/{publication}/activity"
requires:
  - CAP-2
evidence:
  - kind: test
    resource: tests/acceptance/interface-workflows.py
    proves: "Exercises inherited administration, signed content, ownership transfer, guest link revocation, erasure, and activity with real providers."
---

# Administer publications

An En policy grant gives administrators access to deployment-wide catalogs
and lets them inspect content and manage publications across owners.
The catalog includes archived publications and erased tombstones. The
activity feed identifies calls that rely on inherited authority, including
content grants. Publishing and guest redemption use their own permissions.
[Administrator provisioning](../user/operate-standalone.md#deployment-administrators)

## Evidence

- Exercises the two deployment listings, inherited actions and audit, and publishing denial with real providers. [interface-workflows.py](../../tests/acceptance/interface-workflows.py)
