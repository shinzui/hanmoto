---
type: Friction Entry
title: "The retained Nix application scope uses an older Baikai release"
description: "Cabal resolved the current Baikai release, but the retained Nix composition uses a different released cohort."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-12-15T12:36:45Z"
frictionId: FRIC-26
status: "accepted"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/haskell-nix"
plan: "docs/plans/32-launch-interactive-agent-assistance-from-the-hanmoto-cli.md"
workaround: "Read the pinned family snapshots and verify the interactive APIs against the corresponding released Baikai tags, then use bounds compatible with both build paths."
resolution: "Use the released Baikai versions selected by the pinned Nix runtime and apply the same SDK compatibility bounds in Cabal."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-12-15T12:43:21Z"
    change: "Retained the runtime cohort after verifying both build paths and provider launch contracts."
---
# The retained Nix application scope uses an older Baikai release

## Attempted

Check Cabal and nix build .#hanmoto against the released Baikai interactive API.

## Encountered

Cabal selected Baikai 0.11.0.0. The Nix client reported missing baikai >=0.11.0.0 because shikumi-baikai generation 9 selects 0.8.0.0.

## Workaround

Read the pinned family snapshots and verify the interactive APIs against the corresponding released Baikai tags, then use bounds compatible with both build paths.
