---
type: Friction Entry
title: "WebKit automation hit a provisional target assertion during session coverage"
description: "Running the complete Chromium-oriented browser journey with Playwright WebKit interrupted the viewer regression check."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-12-04T22:05:30Z"
frictionId: FRIC-25
status: "accepted"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "https://github.com/microsoft/playwright"
affectedVersion: "1.65.1"
plan: "docs/plans/28-verify-published-links-with-ordinary-readers-across-deployments.md"
workaround: "Run the link and authored-content scenario in both engines and retain the separate session replication and rotation coverage in Chromium."
resolution: "Chromium runs the session replication scenario, and both Chromium and WebKit run the reader and isolated content checks."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-12-04T22:10:07Z"
    change: "Keep both engine checks with a fixture boundary at their common viewer scenario."
---
# WebKit automation hit a provisional target assertion during session coverage

## Attempted

Run the existing member viewer and session scenarios with HANMOTO_BROWSER_ENGINE=webkit.

## Encountered

Playwright raised an assertion in _WKPage._onTargetCreated during repeated session navigation.

## Workaround

Run the link and authored-content scenario in both engines and retain the separate session replication and rotation coverage in Chromium.
