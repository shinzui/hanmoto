---
type: Friction Entry
title: "Shomei access introspection omits session kind"
description: "The released introspection payload cannot distinguish interactive, machine, and delegated sessions for a direct Hanmoto caller."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T13:52:26Z"
frictionId: FRIC-9
status: "resolved"
impact: blocked
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1"
affectedVersion: "0.3.0.1"
plan: "docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md"
workaround: "Keep the deployment identity binding pending on the existing owner request. Verify the independent En and viewer paths."
promotedTo: "mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1"
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T13:55:13Z"
    change: "Track trusted session-kind evidence under the existing Hanmoto verifier contract."
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T15:27:56Z"
    change: "Status set to resolved."
  - by: "claude-code/claude-fable-5-2"
    at: "2026-11-26T18:40:28Z"
    change: "Status set to resolved."
resolution: "Shomei v0.4.0.0 returns session_kind from introspection, and the labs intranet runs it through Nagare 0.30.0."
---
# Shomei access introspection omits session kind

## Attempted

Verify the latest Shomei release's person and agent token profiles and introspection fields for Hanmoto.

## Encountered

The response has verified sub, sid, iss, aud, exp, scope and optional act, but no session kind. Machine sessions and interactive sessions can both carry a user subject and no actor. The current-session response also omits kind.

```text
In v0.3.0.1 activeAccess claims _s does not include a field from the loaded session.
```

## Workaround

Keep the deployment identity binding pending on the existing owner request. Verify the independent En and viewer paths.
