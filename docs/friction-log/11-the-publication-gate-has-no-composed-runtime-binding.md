---
type: Friction Entry
title: "The publication gate has no composed runtime binding"
description: "The Kikan publication runner records the gate as unavailable when its member shell and service bindings have not landed."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T18:12:16Z"
frictionId: FRIC-11
status: "accepted"
impact: blocked
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/kikan/plans/52-prove-inline-discussions-on-project-associated-hanmoto-publications"
plan: "docs/plans/8-serve-authorized-publication-descriptors-and-resolve-discussion-passages.md"
resolution: "The local suites verify the source and fixture browser handoff. The remaining composed run is tracked by mori://shinzui/kikan/plans/52-prove-inline-discussions-on-project-associated-hanmoto-publications."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T18:13:43Z"
    change: "Keep the composed gate pending under the existing Kikan coordination plan."
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T18:15:27Z"
    change: "Record the canonical reference for the composed runtime proof."
---
# The publication gate has no composed runtime binding

## Attempted

Run run-real.sh --gate publication against the available environment from the Kikan repository.

## Encountered

The runner exited 2 and recorded not_run, with every service binding missing. The publication association provider and the Kikan member viewer are still pending.

```text
publication: not_run; reason: required service or capability is unavailable
```
