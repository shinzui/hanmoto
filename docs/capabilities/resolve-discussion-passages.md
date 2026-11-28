---
type: Capability
title: "Validate and resolve publication passages"
description: "Serve authorized canonical revision text and validate or relocate a recorded passage using a trusted publication association."
capabilityId: CAP-5
tags: ["discussion", "selectors", "api"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-core
  - hanmoto-api
  - hanmoto-server
interface:
  - "discussionSource"
  - "validatePassage"
  - "resolvePassage"
evidence:
  - kind: test
    resource: hanmoto-server/test/ManagementTest.hs
    proves: "Exercises authorized descriptors, revision and digest checks, and original, relocated, ambiguous, and orphaned passages using an association fixture."
  - kind: test
    resource: hanmoto-server/test/browser-isolation.mjs
    proves: "Checks that the browser bridge captures Unicode scalar positions and the fixture shell discards a message from a replaced frame."
---

# Validate and resolve publication passages

With a trusted association lookup supplied to the management application, a consumer can request canonical entry text for the exact permitted revision and validate an original quote and range. Resolution on a newer revision returns a location, candidate ranges, or an orphaned result while preserving the original snapshot.

The HTTP and browser paths have fixture evidence. The standalone API answers from the stored Mori project association, so an associated publication accepts its unpinned `mori://…/publications/<slug>` reference. Composed thread creation and reopening are tracked with Kikan and Danwa. [API reference](../user/publication-api.md) · [Discussion ExecPlan](../plans/8-serve-authorized-publication-descriptors-and-resolve-discussion-passages.md)

## Evidence

- Exercises authorized descriptors, revision and digest checks, and original, relocated, ambiguous, and orphaned passages using an association fixture. [ManagementTest.hs](../../hanmoto-server/test/ManagementTest.hs)
- Checks that the browser bridge captures Unicode scalar positions and the fixture shell discards a message from a replaced frame. [browser-isolation.mjs](../../hanmoto-server/test/browser-isolation.mjs)
