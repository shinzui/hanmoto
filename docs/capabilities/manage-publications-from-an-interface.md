---
type: Capability
title: "Manage publications from an interface"
description: "Discover the caller's capabilities and manage visible publications from an allowed browser origin."
capabilityId: CAP-6
tags: ["browser", "cli", "management", "pagination"]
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
  - hanmoto-client
interface:
  - "hanmoto list"
  - "/v1/session"
  - "/v1/publications"
  - "/v1/publications/{publication}"
  - "/v1/publications/{publication}/revisions"
  - "/v1/publications/{publication}/roles/{role}"
  - "/v1/publications/{publication}/shares"
  - "/v1/publications/{publication}/labels"
  - "/v1/publications/{publication}/activity"
requires:
  - CAP-2
evidence:
  - kind: test
    resource: tests/acceptance/interface-workflows.py
    proves: "Runs the person journey against real Shomei, En and PostgreSQL, including pagination, revisions and publication management."
  - kind: test
    resource: tests/acceptance/interface-browser.mjs
    proves: "Chromium publishes with a proxied Blob upload and reads a problem response from an allowed origin. A foreign origin is blocked."
  - kind: test
    resource: hanmoto-server/test/CliAcceptance.hs
    proves: "Lists the caller's visible publications from the CLI by lifecycle, relationship and title, hiding another person's page."
---

# Manage publications from an interface

An authenticated interface can discover session and publication permissions.
It can page the visible catalog by lifecycle, relationship or title, and
read revision history, role holders, guest link lifecycles, labels and activity.
Configured browser origins can make bearer-authenticated management calls,
including streaming uploads through the API. The `hanmoto list` command pages the
same catalog and prints it as one JSON array, so a person can find a publication
to adopt without the browser. [Interface guide](../user/build-a-management-interface.md) · [Publishing guide](../user/publish-and-revise.md)

## Evidence

- Exercises session capabilities, two-page listing, revision publishing and authenticated management with real providers. [interface-workflows.py](../../tests/acceptance/interface-workflows.py)
- Exercises proxied uploads, readable errors and origin refusal in Chromium. [interface-browser.mjs](../../tests/acceptance/interface-browser.mjs)
- Lists the caller's visible publications from the CLI by lifecycle, relationship and title, hiding another person's page. [CliAcceptance.hs](../../hanmoto-server/test/CliAcceptance.hs)
