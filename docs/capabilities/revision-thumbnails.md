---
type: Capability
title: "Serve revision thumbnails"
description: "Render and serve an authorized WebP preview of a revision's entry page."
capabilityId: CAP-8
tags: ["publications", "revisions", "rendering"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-12-18T04:11:00Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-api
  - hanmoto-server
interface:
  - "/v1/publications/{publication}/revisions/{revision}/thumbnail"
requires:
  - CAP-2
evidence:
  - kind: test
    resource: tests/acceptance/thumbnails.py
    proves: "Publishes an HTML fixture, reads its thumbnail with revision authority, and verifies retirement removes the image."
---

# Serve revision thumbnails

An authorized management client can retrieve a 1920 × 1200 WebP preview of the
top of the revision's entry page. Capture runs asynchronously in an optional
isolated renderer. The image is stored in publication storage and removed
when the revision is withdrawn or the publication is erased.

See [Revision thumbnails](../user/publication-api.md#revision-thumbnails).
