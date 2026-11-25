---
type: Capability
title: "Share revisions with guests"
description: "Issue expiring pinned or follow-current links that guests can redeem and authorized managers can revoke."
capabilityId: CAP-4
tags: ["sharing", "guest", "revocation"]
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
  - hanmoto-client
interface:
  - "hanmoto share create"
  - "hanmoto share revoke"
  - "/s/{token}"
requires:
  - CAP-3
evidence:
  - kind: test
    resource: tests/acceptance/standalone-management.py
    proves: "Exercises pinned and follow-current links, permission denial, expiry, revocation, archive, withdrawal, and erasure with real services."
  - kind: test
    resource: tests/acceptance/guest-browser.mjs
    proves: "Exercises the guest shell and full-screen content on separate origins in Chromium."
---

# Share revisions with guests

Managers can issue a guest link for a fixed revision or explicitly follow the current pointer. Hanmoto stores the token digest and returns the URL once. The share host checks link status, publication lifecycle, revision availability, and En before issuing a grant.

Redemption uses [isolated revision serving](serve-isolated-revisions.md). Revocation stops new visits immediately. A grant already issued can remain usable through its expiry or the earlier withdrawal bound. [Guest sharing guide](../user/share-a-publication.md)

## Evidence

- Exercises pinned and follow-current links, permission denial, expiry, revocation, archive, withdrawal, and erasure with real services. [standalone-management.py](../../tests/acceptance/standalone-management.py)
- Exercises the guest shell and full-screen content on separate origins in Chromium. [guest-browser.mjs](../../tests/acceptance/guest-browser.mjs)
