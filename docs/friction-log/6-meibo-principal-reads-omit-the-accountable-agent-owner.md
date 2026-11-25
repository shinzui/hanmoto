---
type: Friction Entry
title: "Meibo principal reads omit the accountable agent owner"
description: "The current client contract can resolve an active linked principal but does not expose its accountable owner to Hanmoto at publication creation."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T05:34:10Z"
frictionId: FRIC-6
status: "promoted"
impact: blocked
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/meibo/docs/initial-spec"
affectedVersion: "unreleased"
plan: "docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md"
tags:
  - "authorization"
promotedTo: "mori://shinzui/meibo/okf/improvement-requests/concepts/IR-3"
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T06:07:32Z"
    change: "Filed the owner-side request for a typed, authorized accountable-owner read."
---
# Meibo principal reads omit the accountable agent owner

## Attempted

Trace by-credential, getById and agent owner routes through the Meibo API and inspect upstream release tags.

## Encountered

The principal response omits the accountable owner. The current agent-owner route is a write, and no released directory client has a read for it.

```text
The principal DTO exposes identity and lifecycle. PUT /v1/agents/{id}/owner returns AgentOwnershipView only as the result of setting the owner.
```
