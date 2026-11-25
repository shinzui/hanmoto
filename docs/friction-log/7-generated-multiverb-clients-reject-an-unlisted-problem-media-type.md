---
type: Friction Entry
title: "Generated MultiVerb clients reject an unlisted problem media type"
description: "The typed management fixture reached the declared 503 response and the generated client rejected its RFC 9457 body before decoding it."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T05:35:04Z"
frictionId: FRIC-7
status: logged
impact: detour
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/haskell-jitsurei/docs/api-rfc9457-problem-details"
affectedVersion: "0.20.3.0"
plan: "docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md"
workaround: "List both JSON and ProblemJson in MultiVerb and use RespondAs JSON on the success alternative. Verify the generated client and OpenAPI output."
tags:
  - "servant"
---
# Generated MultiVerb clients reject an unlisted problem media type

## Attempted

Declare application/problem+json on RespondAs error alternatives and use JSON as the shared MultiVerb media list, then run just management-test.

## Encountered

The server emitted problem JSON, but the generated client checked the shared media list before decoding the response alternative.

```text
Servant client returned UnsupportedContentType application/problem+json for the expected 503.
```

## Workaround

List both JSON and ProblemJson in MultiVerb and use RespondAs JSON on the success alternative. Verify the generated client and OpenAPI output.
