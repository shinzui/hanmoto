---
type: Friction Entry
title: "The Nix application scope selected the older Relay cohort"
description: "Nix kept the runtime registry's older Relay packages even with local application registry entries, so the production package constraint failed."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-27T14:24:04Z"
frictionId: FRIC-15
status: "resolved"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hanmoto"
plan: "docs/plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md"
workaround: "Override the application scope's Relay package set from the same hash-pinned Hackage releases as Cabal."
resolution: "The released uncounted Relay contract is identical in 0.1.1.2 and 0.2.0.0. The application accepts both cohorts and retains the shared Nix package selection."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-27T14:27:12Z"
    change: "Honor the retained Nix cohort and check the shared uncounted contract."
---
# The Nix application scope selected the older Relay cohort

## Attempted

Build the Hanmoto Nix package with the released Relay 0.2 cohort.

## Encountered

Cabal configuration under Nix reported missing relay-pagination and relay-pagination-hasql at >=0.2.0.0.

## Workaround

Override the application scope's Relay package set from the same hash-pinned Hackage releases as Cabal.
