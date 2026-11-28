---
type: Friction Entry
title: "Disposable Nix image builder defaults to one build job"
description: "The default job limit serialized the uncached Linux dependency build in the ten-vCPU Apple container."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-28T06:02:01Z"
frictionId: FRIC-19
status: "resolved"
impact: detour
kind: environment
origin: "mori://shinzui/hanmoto"
affects: "https://nix.dev/manual/nix/latest/command-ref/conf-file.html#conf-max-jobs"
plan: "docs/plans/18-roll-out-the-hanmoto-member-experience-on-labs.md"
workaround: "Use the same container and exact source snapshot with an explicit five-job limit and one core per build."
resolution: "Set the Nix job and per-build core limits explicitly for the Apple container."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-28T06:08:58Z"
    change: "The same source snapshot progressed across five concurrent builds."
---
# Disposable Nix image builder defaults to one build job

## Attempted

Build the Linux/amd64 reader candidate with nix run path:/work#dockerImage.copyTo in the local Apple container.

## Encountered

The disposable Nix image reported max-jobs=1 while rebuilding dependencies from source.

## Workaround

Use the same container and exact source snapshot with an explicit five-job limit and one core per build.
