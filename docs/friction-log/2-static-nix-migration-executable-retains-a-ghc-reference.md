---
type: Friction Entry
title: "Static Nix migration executable retains a GHC reference"
description: "The module example uses justStaticExecutables, but the embedded pg-migrate executable failed the compiler reference check."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T04:08:42Z"
frictionId: FRIC-2
status: "accepted"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "https://github.com/NixOS/nixpkgs"
plan: "docs/plans/1-seed-the-keiro-service-and-migrate-postgresql.md"
workaround: "Build the executables with regular native linkage and select their separate bin outputs."
resolution: "Use the regular native executable output for the migration tool and keep packaging constraints in the application module."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T04:09:55Z"
    change: "The server and migration outputs both build using separate bin outputs."
---
# Static Nix migration executable retains a GHC reference

## Attempted

Build the application outputs with the module example’s justStaticExecutables via nix build .#hanmoto-server .#hanmoto-migrate --no-link --no-write-lock-file.

## Encountered

The build reached Nix reference checking and rejected the GHC 9.12.4 reference in hanmoto-migrations.

## Workaround

Build the executables with regular native linkage and select their separate bin outputs.
