---
type: Friction Entry
title: "Settei reports rejected public profile objects verbatim"
description: "Testing bad profile input exposed raw strings in explain output and required a validator boundary."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-12-04T21:39:09Z"
frictionId: FRIC-24
status: "accepted"
impact: detour
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/settei/packages/settei"
affectedVersion: "0.3.0.0"
plan: "docs/plans/25-configure-named-hanmoto-servers-with-settei.md"
workaround: "Carry a secret-safe decoder failure through to validate and render a fixed invalid marker for rejected public values."
resolution: "The CLI retains Settei origins and projects explain output from explicitly typed public fields before validation and rendering."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-12-04T21:43:14Z"
    change: "Keep a local regression until Settei can render validated external candidates through the public setting renderer."
---
# Settei reports rejected public profile objects verbatim

## Attempted

Use a typed publicSettingWithRenderer for the servers list and run hanmoto --explain-config on a record containing an unknown field.

## Encountered

The public renderer was bypassed for decoding failures and Settei printed the rejected RawArray, including the value on the unknown field.

## Workaround

Carry a secret-safe decoder failure through to validate and render a fixed invalid marker for rejected public values.
