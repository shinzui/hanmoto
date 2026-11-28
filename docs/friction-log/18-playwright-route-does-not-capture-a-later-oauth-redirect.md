---
type: Friction Entry
title: "Playwright route does not capture a later OAuth redirect"
description: "Capturing the one-use callback through page.route left the real authorization exchange running before the moved-callback check."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-28T05:38:09Z"
frictionId: FRIC-18
status: "resolved"
impact: detour
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "https://playwright.dev/docs/api/class-page#page-route"
affectedVersion: "1.65.1"
plan: "docs/plans/15-open-hanmoto-publication-links-with-labs-sign-in.md"
workaround: "Hold the one-use Location at the disposable issuer front end before letting either browser follow it."
resolution: "The disposable issuer holds the redirect until the browser binding test releases it."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-28T05:38:15Z"
    change: "Keep callback control at the fixture issuer boundary."
---
# Playwright route does not capture a later OAuth redirect

## Attempted

Intercept the Shomei callback with page.route during a sign-in redirect chain.

## Encountered

The browser reached the local destination while the route callback never ran.

## Workaround

Hold the one-use Location at the disposable issuer front end before letting either browser follow it.
