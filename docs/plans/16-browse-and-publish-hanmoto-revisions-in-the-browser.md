---
id: 16
slug: browse-and-publish-hanmoto-revisions-in-the-browser
title: "Browse and publish Hanmoto revisions in the browser"
kind: exec-plan
created_at: 2026-11-27T21:20:18Z
intention: "intention_01m8fe87rfejhvtr4m9bk1frsr"
master_plan: "docs/masterplans/3-make-hanmoto-usable-for-labs-members.md"
provenance:
  created_by:
    model: "gpt-6.2-sol"
    harness: "codex-cli"
    at: 2026-11-27T21:20:18Z
---

# Browse and publish Hanmoto revisions in the browser

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).

## Purpose / Big Picture

An ordinary Labs member opens Hanmoto at its root and sees the publications they may access. A person with creator authority can choose an HTML file or a folder with its assets, enter a title, publish, and open or copy the revision's link. A person allowed to revise a publication can upload a new revision from its detail screen. These actions use the Labs browser session.

## Progress

- [ ] M1. The browser shows an authorized, searchable catalog and a usable publication detail screen. A member sees actions based on En capabilities. The screen supports the built-in links and provides an action area for sharing.
- [ ] M2. A non-admin author publishes a two-file bundle, opens the result, and publishes a second revision. Upload retries and concurrent current changes produce useful recovery without extra revisions.

## Surprises & Discoveries

## Decision Log

- 2026-11-27. Use the existing browser upload proxy and typed management operations. Start with a single HTML file or a selected directory containing `index.html`. This provides a usable browser publishing flow for the same bundles the CLI already accepts.

## Outcomes & Retrospective

## Context and Orientation

`hanmoto-server/src/Hanmoto/Server/App.hs` owns viewer-host routes. Existing embedded browser assets are under `hanmoto-server/viewer/`. Add catalog and publication detail assets alongside the viewer and serve them from the same origin. Use `/` for the catalog and `/manage/publications/{publication}` for publication detail and actions. Current and pinned reading links use the existing `/publications/` routes. Publication data types live in `hanmoto-api/src/Hanmoto/Api/Publication.hs`, session capabilities in `hanmoto-api/src/Hanmoto/Session/Api.hs`, and the concrete HTTP contract in `docs/openapi.json`.

The browser API mount from the sign-in plan exposes existing management operations with the caller's Hanmoto browser session. The catalog already filters titles and IDs through En before paging. An opaque cursor marks the next page and can be passed back as `after`. Capabilities are strings such as `create_publication` or `publish` and describe available actions. En checks permissions again when the action runs. The browser upload proxy accepts one raw file per missing digest and lets the service write to its configured bucket. [Management interface guide](../user/build-a-management-interface.md) · [Browser HTTP boundary](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) · [Catalog](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) · [Manifest encoding](../adr/002-canonical-manifest-bytes.md) · [Revision receipts](../adr/003-commit-revision-facts-and-receipts-together.md)

## Plan of Work

M1. Extend the allowed browser routes at `/app/api/v1` for the catalog and revision lists. At the root, use the shared login flow and read session capabilities. List recent publications, search by title, and page forward. Provide clear empty, loading, expired session and unavailable states. Open the detail screen from a result and provide stable links to current and accessible pinned revisions. Show the **New publication** and revision upload controls according to capabilities as their workflows become usable. Expose an action area on detail so sharing can be implemented and tested against an existing publication before the upload form is ready.

M2. Add a title and file or directory picker for a new publication, and the same picker for a new revision. For a selected single HTML file, use it as the entry. For a directory, strip the selected directory prefix and require a top-level `index.html`. Derive relative paths, byte sizes, media types and SHA-256 digests from the selection. Validate paths, limits and the entry early using the service's documented manifest and status behavior. Use a fresh `pub_` TypeID and an idempotency key for creation. An idempotency key is a stable identifier attached to retries of the same write. Prepare the upload manifest through the API, send only missing digests to the proxied PUT route and publish with a stable revision operation key. Preserve identifiers and upload status across retryable errors, and prompt to reselect files after a reload if needed. Send the expected current revision on updates and require a new decision if the server reports a conflict. Open or copy the grant-free viewer URL from the successful result. Keep direct signed GCS uploads available to native clients.

## Concrete Steps

From the Hanmoto root, extend the disposable browser harness under `tests/acceptance/` to create two ordinary people, including one with creator authority. Add `just member-publish-test` following the Playwright and real-provider setup in `just interface-test`. Set `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER` and `EN_MIGRATE` to the disposable provider binaries before running the tests.

```bash
nix develop
just member-publish-test
just interface-test
just cli-publish-test
```

The new browser run should report an authorized catalog, successful first and second revisions, and a denied non-creator. The existing management journey and CLI tests should pass with the same API contract.

## Validation and Acceptance

For M1, seed a visible publication and an unrelated publication. The first appears for its reader, including in search. The unrelated title and ID stay absent from their catalog. An ordinary person without creator authority sees the permitted catalog but lacks a creation action, and an attempted server-side create using that session is denied. An enrolled non-admin creator can navigate to the creation flow. From detail, a member can open a current or pinned URL once the signed-in viewer is available.

For M2, publish an HTML file plus a relative asset from the directory picker, then load both from the viewer. Publish a second revision from detail. Repeat a write with the same intent after an interrupted response and verify only one publication and one revision for that intent. Cause a current-pointer conflict and show the current item for review before a new attempt. Exercise a bundle missing its entry, a permission revoked after rendering an action, and a browser session that needs renewal during the workflow. Keep a single-file fixture to prove it can publish without a folder.

## Idempotence and Recovery

Retry the same creation or revision operation with its original identifiers and content. Resume staging missing digests when the upload is valid. If staging expired, recover through the existing upload preparation contract and verify the selected bytes before continuing. Preserve the current revision after a validation failure, permission failure or interrupted upload. Never substitute a different current precondition on a conflict without a new person decision.

## Interfaces and Dependencies

Hard prerequisite is M1 of [docs/plans/15-open-hanmoto-publication-links-with-labs-sign-in.md](15-open-hanmoto-publication-links-with-labs-sign-in.md), which delivers the same-origin browser API mount and working session. Its M2 is a soft dependency during build and supplies the integrated reader experience. This plan owns the root catalog, publication detail route and action area. M1 is the prerequisite for [docs/plans/17-share-hanmoto-publications-from-the-browser.md](17-share-hanmoto-publications-from-the-browser.md). [docs/plans/18-roll-out-the-hanmoto-member-experience-on-labs.md](18-roll-out-the-hanmoto-member-experience-on-labs.md) verifies the complete workflow in Labs.
