---
type: Friction Entry
title: "Reconfiguring a dependency-applied Seihou module reports every managed file as a conflict"
description: "seihou run nix-haskell-flake listed ten managed files as conflicts although seihou diff showed them unchanged, because the module had been applied through haskell-keiro-project."
generated:
  by: "claude-code/claude-opus-5-5"
  at: "2026-11-28T21:50:18Z"
frictionId: FRIC-22
status: logged
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/seihou"
plan: "docs/plans/6-associate-mori-projects-and-deliver-publication-events.md"
workaround: "Recorded nix.kafka in .seihou/config.dhall, reran with --force on a clean tree, and reviewed the diff: only nix/haskell.nix changed, adding rdkafka."
---
# Reconfiguring a dependency-applied Seihou module reports every managed file as a conflict

## Attempted

Enabling nix.kafka for librdkafka in the Hanmoto dev shell

## Encountered

The dry run reported 10 conflicts and 1 file to write; seihou diff reported 31 unchanged files and only .gitignore modified.

```text
1 files to write, 10 conflicts
```

## Workaround

Recorded nix.kafka in .seihou/config.dhall, reran with --force on a clean tree, and reviewed the diff: only nix/haskell.nix changed, adding rdkafka.
