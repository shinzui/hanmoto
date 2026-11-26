---
type: Friction Entry
title: "Nagare application schemas lack the Hanmoto cloud resources"
description: "The current typed deployment path cannot declare Hanmoto’s private bucket, isolated content route and signing key rotation."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T15:40:30Z"
frictionId: FRIC-10
status: "resolved"
impact: blocked
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55"
plan: "docs/plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md"
workaround: "Validate the Hanmoto configuration and run the disposable standalone stack while keeping the live deployment gate open."
promotedTo: "mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55"
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T15:42:58Z"
    change: "The existing Nagare resource request tracks the typed render and workload identity gaps."
  - by: "claude-code/claude-fable-5-2"
    at: "2026-11-26T14:49:21Z"
    change: "IR-55 completed, so the render blocker is gone."
resolution: "Nagare 0.29.0 provides app object buckets, content domains and signing key sets. nagare/ declares all three for Hanmoto and the application renders. The live deployment run is tracked by the plan."
---
# Nagare application schemas lack the Hanmoto cloud resources

## Attempted

Inspect Nagare’s current typed Application and reviewed deployment guide for the M1 render.

## Encountered

The supported Application carries a web service, workers, databases, brokers and tasks. The app bucket, workload signBlob permission and key rotation required by this plan are still proposed.

## Workaround

Validate the Hanmoto configuration and run the disposable standalone stack while keeping the live deployment gate open.
