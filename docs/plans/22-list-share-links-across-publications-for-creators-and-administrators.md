---
id: 22
slug: list-share-links-across-publications-for-creators-and-administrators
title: "List share links across publications for creators and administrators"
kind: exec-plan
created_at: 2026-11-30T06:00:12Z
intention: "intention_01m8ngkkk7evsb6dftv82z2s3j"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-30T06:00:12Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-30T21:19:33Z
      mode: "implement"
      note: "Implement and verify the creator and administrator share collections"
---

# List share links across publications for creators and administrators

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A console can page through the caller’s share links in one request per page, even when the caller has shared more than 25 publications. Administrators can use a second route to find links across the deployment. Each result identifies the publication it opens. The four acceptance criteria come from [IR-1](../improvement-requests/list-share-links-across-publications.md).

## Progress

- [x] 2026-11-30. The creator collection passed forward and backward pagination over 30 publications with tied timestamps, creator isolation on a shared publication, and loss of access between pages.
- [x] 2026-11-30. The administrator collection passed deployment-wide listing, single and combined filters, filtered cursor pagination, current-owner changes, and archived and erased publication cases.
- [x] 2026-11-30. The documented API passed `just share-test` with two creators and an administrator, all 13 pagination tests, all 14 OpenAPI tests, `just openapi-check`, and `just docs-check`.

## Surprises & Discoveries

2026-11-30. The standalone test showed that the En lookup can still include
erased publications. The per-publication listing checks for an active publication
after checking En, so the creator collection also filters by active publication
in PostgreSQL. The administrator collection still includes issued links from
archived and erased publications.

2026-11-30. PostgreSQL 18.6 used a bounded sort for the creator and unfiltered
administrator pages on a disposable fixture with 30 publications, tied activation
times, and 32 share rows. The fully filtered administrator query reduced to a
single row before sorting. All three executed in under 0.1 ms on that fixture.

## Decision Log

2026-11-30. Interpret the administrator’s `owner` filter as the current publication owner, consistent with the administrator publication catalog. The member route selects the recorded link creator. Test with different people in those roles and with a transferred publication.

2026-11-30. Keep the existing indexes for this change. The fixture supports the
acceptance workload with the current schema. A deployment-scale workload would
be needed to justify and measure a global index.

## Outcomes & Retrospective

Both collections return publication IDs and current titles with the existing
share metadata. The standalone HTTP journey covers all four IR-1 criteria and
checks response fields for bearer material. The pagination suite also verifies
that both collections use the server clock at the exact expiry boundary and
preserve revoked status after expiry. The management guide and generated
OpenAPI schema describe the consumer contract. ADR 011 records authorization,
publication lifecycle, and current-owner semantics.

## Context and Orientation

In `hanmoto-api/src/Hanmoto/Api.hs`, the management routes sit under `/v1/publications` and the administration routes under `/v1/admin`. The existing publication-specific handler in `hanmoto-server/src/Hanmoto/Server/Management.hs` checks share permission and supplies the current time to `listShares` in `hanmoto-server/src/Hanmoto/Server/ShareStore.hs`. This query already excludes unissued reservations, computes status and orders by creation time descending then share ID ascending. Relay is the existing page format with edges, opaque position cursors and page information. The publication catalog in `hanmoto-core/src/Hanmoto/Publication/Catalog.hs` provides current title and owner, including nullable metadata for erased publications.

[ADR 005](../adr/005-gate-management-on-publication-authority.md) and [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) require obtaining the caller’s authorized publication IDs from En, the permission service, and applying them before returning catalog data. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) gives deployment reads a separate policy check. [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) describes the difference between a pending reservation and an issued link and why a listing must never return the bearer secret.

## Plan of Work

**Milestone 1 — Creator listing.** Add a sibling route in `hanmoto-api/src/Hanmoto/Api.hs` for `GET /v1/shares?creator=me&status=active` and wire it in `hanmoto-server/src/Hanmoto/Server/App.hs`. Define its response using the share fields in `hanmoto-api/src/Hanmoto/Api/Publication/Access.hs` plus `publication` and `title` on each node. Preserve the existing publication-specific response contract. Default an omitted creator to the verified caller. Reject a different creator with 403 before querying. Resolve the caller’s full `share_internal` publication set through the authority lookup. Intersect it with the recorded creator and active catalog publications in one paged database query. Reuse the effective-status calculation, sort keys, cursor handling and row decoding of the existing share listing. Apply every restriction before ordering and limiting. Test two pages with ties, a link created by a second caller on the same publication, and loss of share permission between requests.

**Milestone 2 — Administrator listing.** Add `GET /v1/admin/shares` in `hanmoto-api/src/Hanmoto/Administration/Api.hs` and wire it in `hanmoto-server/src/Hanmoto/Administration/Handler.hs`. Use the administrator publications handler’s verified policy check for `can_administer` on `publication_policy:hanmoto`. Start from all issued links and apply each supplied filter with AND. Reuse the creator route’s ordering, row shape and paging. Preserve nullable title after erasure and use the catalog’s current owner for comparisons. In both routes accept statuses active, revoked, expired and any, defaulting to any. Use one server timestamp per request. A revoked link stays revoked even after its expiry. Test the proposed SQL against the fixture with tied keys and review its query plan before adding an index. The existing index in `hanmoto-migrations/migrations/application/0010-share-link-times.sql` leads with publication ID.

**Milestone 3 — Consumer contract.** Exercise both routes through the running server in `tests/acceptance/standalone-management.py` and update `docs/user/build-a-management-interface.md` with example requests, permission requirements, filter defaults and cursor use. Regenerate `docs/openapi.json` and check coverage in `hanmoto-api/test/OpenApiTest.hs`. A consumer should be able to render both listings using only the returned nodes.

## Concrete Steps

From the repository root in the development shell, use the pagination suite while implementing the queries. Run the HTTP and schema checks after wiring the handlers.

```bash
nix develop
cabal test hanmoto-api:hanmoto-api-openapi hanmoto-server:hanmoto-server-pagination
just openapi
just openapi-check
just share-test
just docs-check
```

Set the provider binary paths before running `just share-test` as described in
[Operate standalone Hanmoto](../user/operate-standalone.md#verify). The suites
and recipes must exit zero. The generated spec should expose both collection
paths, all filters and the publication fields on each result.

## Validation and Acceptance

For AC-1, issue one active link on each of 30 publications for one caller. Walk `first=7` and successive `after` cursors and compare the concatenated IDs to the 30 expected IDs in the specified order. Reverse-page with `last` and `before` across a tie. Retain the existing maximum of 100 and the JSON 400 response for malformed pagination. For AC-2, revoke one and expire another against a controlled server clock. Both disappear from active, each appears in its own filter, and any still lists both. Revoke share permission on a third publication and check that its ID and title disappear for the creator. For AC-3 a member requesting another subject gets 403 `permission_denied`. For AC-4 use fixtures with different owners, publications and audiences. Verify the unfiltered admin total, each filter alone and their intersection, including an empty intersection. A member gets 403 on the same admin URL. Assert the responses omit bearer URLs and digests.

## Idempotence and Recovery

Both endpoints are reads. Use fresh test identities and publications for each acceptance run. Keep the existing publication-specific route available during rollout. If query performance needs a new index, add it in the next application migration and exercise the normal migration runner on an existing database before release.

## Interfaces and Dependencies

Keep authentication, En lookup, policy authorization, Hasql database paging and Servant route definitions on their existing boundaries. Both new routes use the existing Relay page envelope and problem responses. The console can adopt these endpoints after the schema is published. Its originating plan is `mori://shinzui/hanmoto-ui/plans/4-share-publications-and-manage-who-can-open-them`.
