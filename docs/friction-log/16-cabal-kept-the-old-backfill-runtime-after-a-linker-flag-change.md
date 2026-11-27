---
type: Friction Entry
title: "Cabal kept the old backfill runtime after a linker flag change"
description: "After adding the required threaded runtime, the incremental Cabal build reused the previous executable and the live check failed again."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-27T14:45:49Z"
frictionId: FRIC-16
status: "accepted"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://haskell/cabal/packages/cabal-install"
plan: "docs/plans/12-record-and-serve-publication-activity.md"
workaround: "Rebuilt after changing the executable source and verified its threaded RTS before rerunning the live fixture."
resolution: "A fresh link uses the threaded runtime. Verified the incremental workaround with the RTS metadata and live run."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-27T14:46:17Z"
    change: "Retain the verified link workaround for future linker-option changes."
---
# Cabal kept the old backfill runtime after a linker flag change

## Attempted

Rebuild the backfill executable after adding -threaded.

## Encountered

Cabal reconfigured the executable without linking it again, and the old RTS reported that registerDelay requires -threaded.

## Workaround

Rebuilt after changing the executable source and verified its threaded RTS before rerunning the live fixture.
