---
type: Friction Entry
title: "Pinned Nix metadata predates the Unicode normalization bounds revision"
description: "The retained runtime selected newer Unicode tables and QuickCheck than the nixpkgs revision of the normalization library permitted."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T04:14:53Z"
frictionId: FRIC-3
status: "accepted"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "https://github.com/NixOS/nixpkgs"
plan: "docs/plans/2-model-publication-manifests-and-revision-history.md"
workaround: "Select the published Hackage revision 10 metadata and retain both versions and upstream tests."
resolution: "Use Hackage revision 10 until the pinned nixpkgs recipe includes it."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T04:42:22Z"
    change: "The published metadata admits the retained scope and preserves upstream tests."
---
# Pinned Nix metadata predates the Unicode normalization bounds revision

## Attempted

Build the development shell with unicode-transforms 0.4.0.1 from the pinned nixpkgs recipe.

## Encountered

The revision 9 recipe rejected retained unicode-data 0.9.0 and QuickCheck 2.18.0.0.

## Workaround

Select the published Hackage revision 10 metadata and retain both versions and upstream tests.
