---
type: Friction Entry
title: "Publish recovery test still stores legacy thumbnails"
description: "The cleanup test stopped at thumbnail creation before checking withdrawal and erasure."
generated:
  by: "codex-cli/gpt-6.3-astra"
  at: "2026-12-25T16:16:08Z"
frictionId: FRIC-31
status: "resolved"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hanmoto"
plan: "docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md"
workaround: "Use the current 1920 by 1200 WebP sample already verified in ManagementTest.hs."
resolution: "Publish recovery now uses the same current WebP as management and the entire suite passes."
amended:
  - by: "codex-cli/gpt-6.3-astra"
    at: "2026-12-25T16:16:36Z"
    change: "Replaced the old thumbnail in the cleanup test without changing storage validation."
---
# Publish recovery test still stores legacy thumbnails

## Attempted

Run just test to check all suites after the live journeys.

## Encountered

PublishRecoveryTest.hs failed with InvalidThumbnail because its write used the old 640 by 400 WebP.

## Workaround

Use the current 1920 by 1200 WebP sample already verified in ManagementTest.hs.
