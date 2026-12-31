---
type: Friction Entry
title: "A fresh Hanmoto development shell delayed local validation"
description: "The project shell spent several minutes fetching its Nix dependencies while the existing terminal toolchain could run the acceptance checks."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-12-31T17:46:21Z"
frictionId: FRIC-33
status: "accepted"
impact: detour
kind: environment
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hanmoto"
plan: "docs/plans/41-list-only-what-a-caller-s-own-roles-grant.md"
workaround: "Run the same Cabal and Just commands with the Nix-provided tools already available in the terminal, including GHC 9.12.4."
resolution: "The acceptance commands passed using the existing Nix-provided toolchain, so cold provisioning did not require a repository change."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-12-31T17:47:39Z"
    change: "Accepted the cold development-shell setup cost after validating with the existing pinned tools."
---
# A fresh Hanmoto development shell delayed local validation

## Attempted

Run nix develop --command cabal build all before the M1 checks.

## Encountered

The shell remained in dependency substitution for several minutes without starting Cabal.

```text
Nix continued printing copying path messages from cache.nixos.org and tan.cachix.org.
```

## Workaround

Run the same Cabal and Just commands with the Nix-provided tools already available in the terminal, including GHC 9.12.4.
