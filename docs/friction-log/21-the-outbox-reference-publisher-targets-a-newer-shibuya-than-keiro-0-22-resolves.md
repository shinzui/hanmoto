---
type: Friction Entry
title: "The outbox reference publisher targets a newer Shibuya than Keiro 0.22 resolves"
description: "The Danwa publisher and the runtime-patterns outbox guide target Keiro 0.26 and Shibuya 0.13, while Keiro 0.22 depends on Shibuya 0.12, whose Adapter has no telemetry field and whose runApp needs the Tracing effect."
generated:
  by: "claude-code/claude-opus-5-5"
  at: "2026-11-28T21:50:16Z"
frictionId: FRIC-21
status: logged
impact: detour
kind: documentation
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/keiro-runtime-patterns/docs/messaging-outbox"
plan: "docs/plans/6-associate-mori-projects-and-deliver-publication-events.md"
workaround: "Depend on shibuya-core ^>=0.12, drop the adapter telemetry field and run the app under runTracingNoop."
---
# The outbox reference publisher targets a newer Shibuya than Keiro 0.22 resolves

## Attempted

Adapting the Danwa Shibuya-supervised outbox publisher for hanmoto-workers

## Encountered

The solver rejected shibuya-core 0.13 against installed keiro 0.22, then 0.12 rejected defaultAdapterTelemetry and the runApp call without Tracing.

```text
conflict: keiro => shibuya-core==0.12.0.0, hanmoto-workers => shibuya-core^>=0.13.0.1
```

## Workaround

Depend on shibuya-core ^>=0.12, drop the adapter telemetry field and run the app under runTracingNoop.
