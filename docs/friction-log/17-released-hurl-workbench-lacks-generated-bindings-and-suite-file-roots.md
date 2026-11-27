---
type: Friction Entry
title: "Released Hurl Workbench lacks generated bindings and suite file roots"
description: "The pinned v0.1.0.0 workspace rejects two fields described by the newer checkout."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-27T14:59:25Z"
frictionId: FRIC-17
status: "resolved"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hurl-workbench"
affectedVersion: "0.1.0.0"
plan: "docs/plans/14-publish-the-interface-developer-guide-and-prove-user-and-administrator-workflows.md"
workaround: "Generate IDs in the disposable runner and keep the test bodies under the workspace file root already set by the released CLI."
resolution: "The disposable runner generates the plain bindings and the released CLI reads checked-in fixture bytes under its default workspace file root. Both recipes execute through the supported CLI."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-27T15:02:16Z"
    change: "Status set to resolved."
---
# Released Hurl Workbench lacks generated bindings and suite file roots

## Attempted

Validate the interface suite with generated TypeIDs and fileRootParameter using just api-validate.

## Encountered

The released workspace schema reports Missing constructor: Generated and its Suite type omits fileRootParameter.

## Workaround

Generate IDs in the disposable runner and keep the test bodies under the workspace file root already set by the released CLI.
