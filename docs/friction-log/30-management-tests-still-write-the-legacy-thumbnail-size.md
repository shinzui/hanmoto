---
type: Friction Entry
title: "Management tests still write the legacy thumbnail size"
description: "The old WebP fixture stops the management suite before authorization checks finish."
generated:
  by: "codex-cli/gpt-6.3-astra"
  at: "2026-12-25T15:48:17Z"
frictionId: FRIC-30
status: "resolved"
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hanmoto"
plan: "docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md"
workaround: "Reuse the current WebP fixture from ThumbnailsTest.hs in the management suite."
resolution: "The management test now writes the current WebP sample."
amended:
  - by: "codex-cli/gpt-6.3-astra"
    at: "2026-12-25T15:48:37Z"
    change: "Updated the test fixture to follow the existing storage contract."
---
# Management tests still write the legacy thumbnail size

## Attempted

Run just management-test for the En authority changes.

## Encountered

Storage.storeThumbnail rejected the 640 by 400 fixture with InvalidThumbnail. New thumbnails must be 1920 by 1200.

## Workaround

Reuse the current WebP fixture from ThumbnailsTest.hs in the management suite.
