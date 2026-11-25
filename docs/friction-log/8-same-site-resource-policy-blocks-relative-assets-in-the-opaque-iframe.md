---
type: Friction Entry
title: "Same-site resource policy blocks relative assets in the opaque iframe"
description: "Chromium rejected authorized relative scripts and styles when the gateway applied same-site CORP to every representation under the required opaque sandbox."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T05:52:52Z"
frictionId: FRIC-8
status: "accepted"
impact: detour
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hanmoto/docs/initial-spec"
affectedVersion: "159.0.8154.6"
plan: "docs/plans/5-serve-isolated-revisions-and-revocable-guest-links.md"
workaround: "Use cross-origin CORP for grant-checked manifest assets and retain same-site CORP for documents and errors. Permit credentialless CORS from the opaque origin for applicable resource types."
tags:
  - "browser"
resolution: "Browsers can load grant-checked subresources while the document retains its opaque sandbox and same-site resource policy."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-25T05:54:53Z"
    change: "Adopt the narrow asset response policy defined by ADR 006 and verified by the Chromium, font and expiry acceptance checks."
---
# Same-site resource policy blocks relative assets in the opaque iframe

## Attempted

Load signed HTML from the separate content domain inside a sandbox that permits scripts and has an opaque origin.

## Encountered

The browser loaded the HTML then blocked its stylesheet and script before they executed.

```text
Chromium 159 reported net::ERR_BLOCKED_BY_RESPONSE.NotSameSite for each relative stylesheet and script.
```

## Workaround

Use cross-origin CORP for grant-checked manifest assets and retain same-site CORP for documents and errors. Permit credentialless CORS from the opaque origin for applicable resource types.
