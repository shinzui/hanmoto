---
type: Capability
title: "Authorize standalone publication management"
description: "Authenticate direct Shomei sessions and enforce publication decisions and relationship writes through En."
capabilityId: CAP-2
tags: ["authorization", "standalone", "management"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-api
  - hanmoto-server
interface:
  - "hanmoto-server"
  - "/v1/publications"
  - "config/publication.en"
evidence:
  - kind: test
    resource: tests/acceptance/standalone-management.py
    proves: "Exercises person, machine, and delegated publishing and reading with real Shomei and En, including revocation and dependency outages."
  - kind: test
    resource: hanmoto-server/test/EnAcceptance.hs
    proves: "Exercises authorization lookup across pages, team access, and idempotent transfer with En."
---

# Authorize standalone publication management

The standalone server verifies Shomei access tokens against the deployment's issuer, audience, and session kind. Agent sessions require the configured scope and a provisioned agent binding. Hanmoto checks En before publication actions and uses its authorized lookup for listings. It retains the acting agent and session on published revisions and records both identities for delegated sessions.

This capability covers direct standalone requests. The Kikan forwarded-proof and directory bindings remain pending. [Operator runbook](../user/operate-standalone.md) · [Management plan](../plans/4-authorize-management-commands-and-ship-the-publishing-cli.md)

## Evidence

- Exercises person, machine, and delegated publishing and reading with real Shomei and En, including revocation and dependency outages. [standalone-management.py](../../tests/acceptance/standalone-management.py)
- Exercises authorization lookup across pages, team access, and idempotent transfer with En. [EnAcceptance.hs](../../hanmoto-server/test/EnAcceptance.hs)
