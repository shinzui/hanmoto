---
type: Capability
title: "Manage deployment membership"
description: "Enroll people in a deployment and check how they hold access, from the CLI or the management API."
capabilityId: CAP-10
tags: ["administration", "authorization", "cli"]
generated:
  by: claude-code/claude-opus-5-6
  at: "2026-12-31T01:41:00Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-api
  - hanmoto-server
  - hanmoto-client
interface:
  - "hanmoto members"
  - "/v1/admin/members"
  - "/v1/admin/members/{member}"
requires:
  - CAP-2
evidence:
  - kind: test
    resource: tests/acceptance/membership.py
    proves: "Enrolls and checks people on two deployments with real Shomei and En, compares the results with sign-in, and probes an En on the previous schema."
  - kind: test
    resource: hanmoto-server/test/EnAcceptance.hs
    proves: "Checks direct and team access, enrollment authority and repeated enrollment against En."
  - kind: test
    resource: hanmoto-server/test/ManagementTest.hs
    proves: "Checks refusals, per-person outcomes, request limits and an authorization outage on both routes."
---

# Manage deployment membership

An operator with the `enroller` or `administrator` grant enrolls people by
Shomei user ID and sees one outcome for each. The check reports whether a
person can use the deployment and whether that comes from their own
membership or from a linked team. Membership gives no access to publications
and no right to create them. Agents and teams are enrolled in En.
[Manage deployment members](../user/operate-standalone.md#manage-deployment-members)

## Evidence

- Exercises enrollment, checks, refusals and retries on two deployments with real providers. [membership.py](../../tests/acceptance/membership.py)
