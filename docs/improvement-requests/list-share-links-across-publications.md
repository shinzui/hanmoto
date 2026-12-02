---
type: Improvement Request
title: List share links across publications, for their creators and for administrators
description: Hanmoto lists share links only per publication; add a "links I created" listing and an administrator listing of every link, so consoles need not fan out one request per publication.
timestamp: "2026-11-30T06:04:03Z"
generated:
  by: claude-code/claude-opus-5-5
  at: "2026-11-30T00:11:22Z"
requestId: IR-1
status: completed
completedAt: "2026-11-30T21:19:33Z"
resolution: "Delivered by mori://shinzui/hanmoto/plans/22-list-share-links-across-publications-for-creators-and-administrators in commit 0952d1a. GET /v1/shares?creator=me and GET /v1/admin/shares return Relay pages of ShareView nodes with publication ID and title. tests/acceptance/standalone-management.py walks 30 publications newest first (AC-1), refuses another creator and non-administrators with 403 permission_denied (AC-3), and checks the administrator owner, publication and audience filters (AC-4); hanmoto-server/test/PaginationTest.hs checks server-clock status filtering at the expiry boundary and revoked status after expiry (AC-2). Verified with disposable services; no deployment rollout is recorded."
targetPlan: mori://shinzui/hanmoto/plans/22-list-share-links-across-publications-for-creators-and-administrators
origin: mori://shinzui/hanmoto-ui/plans/4-share-publications-and-manage-who-can-open-them
acceptanceCriteria:
  - id: AC-1
    statement: A person with active links on more than 25 publications can page through all of them, newest first, with one listing route and Relay pagination.
    verification: Create links on 30 publications as one caller, then walk GET /v1/shares?creator=me&status=active with first and after and count 30 distinct links in createdAt-descending order.
  - id: AC-2
    statement: The status filter uses Hanmoto's own clock, so revoked and expired links are excluded from status=active.
    verification: Revoke one link and let another expire; neither appears under status=active, and each appears under its own status.
  - id: AC-3
    statement: A non-administrator cannot list other people's links; any creator value other than me is refused with 403.
    verification: Call GET /v1/shares?creator=<another subject> as a member and observe 403 permission_denied.
  - id: AC-4
    statement: An administrator listing of every link exists, authorized by can_administer on publication_policy:hanmoto, and filters by owner, publication and audience.
    verification: As an administrator, GET /v1/admin/shares?status=active&owner=<subject>&audience=External returns exactly that owner's active external links; as a member it answers 403.
links:
  - mori://shinzui/hanmoto-ui/plans/5-administer-every-publication
---

# List share links across publications, for their creators and for administrators

## Context

The Hanmoto web console (`mori://shinzui/hanmoto-ui`) has a "Shared by me" page and an admin
catalog that shows each publication's active-link count. Hanmoto lists share links only per
publication (`GET /v1/publications/{publication}/shares`), so the console lists one page of 25
publications with `relation=managed`, then lists each one's active links six requests at a time
(`listMySharesFn` in that repository's `apps/web/src/server/shares.functions.ts`). That is up to
26 Hanmoto calls per page, each authorized through En. The page can only say "active links on the
next 25 publications you manage", links on publications the caller no longer manages are
invisible, and the admin catalog has the same cost over `GET /v1/admin/publications`.

## Requested change

Add two listings, both with the existing Relay page envelope (`first`/`after`, `last`/`before`,
at most 100), ordered by `createdAt` descending then share ID, with `ShareView` nodes extended by
the owning publication's ID and title:

```text
GET /v1/shares?creator=me&status=active|revoked|expired|any
GET /v1/admin/shares?status=active&owner=<principal>&publication=<id>&audience=Internal|External
```

The first lists links the caller created on publications where the caller can still list shares
(`share_internal`); `me` is the only creator value a non-administrator may pass. The second lists
every link in the deployment, authorized like `GET /v1/admin/publications`, with optional filters
that combine.

## Current workaround

The bounded fan-out described above, which the console will replace with these listings.

## Resolution

Completed on 2026-11-30 by
`mori://shinzui/hanmoto/plans/22-list-share-links-across-publications-for-creators-and-administrators`
(commit `0952d1a`). Evidence by criterion:

- AC-1: `tests/acceptance/standalone-management.py` creates links on 30 publications and walks
  `GET /v1/shares?creator=me&status=active` forward in pages of 7, newest first.
- AC-2: `hanmoto-server/test/PaginationTest.hs` checks both listings against the server clock at
  the exact expiry boundary and keeps revoked links revoked after expiry.
- AC-3: the same journey answers `403 permission_denied` for another creator's subject and for a
  member calling `/v1/admin/shares`.
- AC-4: the journey checks `/v1/admin/shares` with owner, publication and audience filters, alone
  and combined, including `status=active&owner=…&audience=External`.

The checks ran against disposable services. This request records no deployment rollout.
