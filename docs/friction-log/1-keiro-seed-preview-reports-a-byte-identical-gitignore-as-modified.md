---
type: Friction Entry
title: "Keiro seed preview reports a byte-identical gitignore as modified"
description: "Repeated module previews reported a write, so the no-drift acceptance check required a Git object comparison."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T04:04:57Z"
frictionId: FRIC-1
status: "accepted"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/seihou-modules/seihou/modules/haskell-keiro-project"
plan: "docs/plans/1-seed-the-keiro-service-and-migrate-postgresql.md"
workaround: "Compare file content before and after reapplication to distinguish real drift from the preview count."
resolution: "Repeated applications preserve the file hash. The preview count may include a byte-identical patch sequence."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T04:09:19Z"
    change: "Verified the no-drift condition by comparing the gitignore content."
---
# Keiro seed preview reports a byte-identical gitignore as modified

## Attempted

Run seihou run haskell-keiro-project --dry-run --var mori.generate=false after applying the same saved settings.

## Encountered

Three nix-haskell-flake patch operations and one haskell-keiro-project patch were shown as modified, and the second apply reported one modified file.

```text
git hash-object .gitignore returned 459c401b8edada5d862d53e034f92daccbd3449e both before and after the repeated apply.
```

## Workaround

Compare file content before and after reapplication to distinguish real drift from the preview count.
