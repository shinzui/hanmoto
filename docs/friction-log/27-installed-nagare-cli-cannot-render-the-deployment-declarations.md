---
type: Friction Entry
title: "Installed Nagare CLI cannot render the deployment declarations"
description: "Nagare 0.28.0 on PATH cannot load the typed storage and key-set modules used by the deployment render test."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-12-18T04:08:14Z"
frictionId: FRIC-27
status: "accepted"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/nagare"
affectedVersion: "0.28.0"
plan: "docs/plans/33-render-store-and-serve-a-thumbnail-of-each-revision.md"
workaround: "Build the newer Nagare CLI from the registered source and pass it through NAGARECTL."
resolution: "Pass a compatible Nagare executable with NAGARECTL when the workstation CLI predates the deployment DSL."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-12-18T04:24:58Z"
    change: "Verified the deployment render with Nagare 0.33.0 selected through NAGARECTL."
---
# Installed Nagare CLI cannot render the deployment declarations

## Attempted

Run just deployment-render-test with the Nagare CLI on PATH.

## Encountered

The embedded DSL lacks Nagare.Dsl.KeySet and does not export BucketBinding from Nagare.Dsl.Types.

## Workaround

Build the newer Nagare CLI from the registered source and pass it through NAGARECTL.
