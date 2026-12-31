---
type: Friction Entry
title: "The interface test times out while Nix builds the workbench wrapper"
description: "The dev shell's hurl-workbench is a nix shell wrapper, so its first use compiled the tool inside a test's 120-second limit."
generated:
  by: "claude-code/claude-opus-5-6"
  at: "2026-12-31T01:42:40Z"
frictionId: FRIC-32
status: logged
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hanmoto"
plan: "docs/plans/34-manage-deployment-membership-with-the-hanmoto-cli.md"
workaround: "Built the pinned revision with nix build before rerunning the test."
---
# The interface test times out while Nix builds the workbench wrapper

## Attempted

Ran the interface journey of just interface-test, which calls hurl-workbench with a 120-second timeout.

## Encountered

The command timed out before any Hurl request ran. The wrapper in nix/keiro-dev-tools.nix runs nix shell on a pinned GitHub revision, and Nix had to compile hurl-workbench and its Haskell dependencies first. Its progress is captured by the test, so the failure looks like a slow server.

```text
subprocess.TimeoutExpired: Command '['hurl-workbench', '--workspace', 'hurl-workbench.dhall', 'test', 'suite', 'interface', ...]' timed out after 120 seconds
```

## Workaround

Built the pinned revision with nix build before rerunning the test.
