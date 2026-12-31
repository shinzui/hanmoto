---
id: 41
slug: list-only-what-a-caller-s-own-roles-grant
title: "List only what a caller's own roles grant"
kind: exec-plan
created_at: 2026-12-31T16:24:32Z
intention: "intention_01mb6eksc0efa8am5hwnnt6jr5"
provenance:
  created_by:
    model: "claude-opus-5-6"
    harness: "claude-code"
    at: 2026-12-31T16:24:32Z
---

# List only what a caller's own roles grant

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A deployment administrator who asks Hanmoto for their publications gets every publication in the deployment, because administrators inherit view access to all of them. Nothing in the API separates "someone gave me this" from "I could open this because I administer the deployment". The web console needs that difference: its reader page should show an administrator the same kind of personal list everyone else gets.

After this change a caller can pass `relation=granted` to the publication and collection listings. It returns what they can view through their own roles: roles on the publication, roles on its collection, and either kind held through a team. It leaves out anything visible only through deployment administration. For everyone who is not an administrator it returns the same rows as `relation=any`.

To see it, sign in as an administrator with no roles. `GET /v1/publications` returns the deployment's publications and `GET /v1/publications?relation=granted` returns an empty page. Give that administrator Viewer on one publication, and the second request returns exactly that publication.


## Progress

- [ ] M1. `relation=granted` works on `GET /v1/publications`, `GET /v1/collections` and `GET /v1/collections/suggestions`, is in `docs/openapi.json`, and passes the management suite.
- [ ] M2. The filter gives the right rows against a real En, and the guides, CLI help and ADR 010 describe it.


## Surprises & Discoveries

(None yet.)


## Decision Log

- Decision: Add a value to the existing `relation` filter instead of a new query parameter or route.
  Rationale: `relation` already selects which En permission the listing looks up. A new value composes with `status`, `q`, `collection`, sorting and paging without new rules.
  Date: 2026-12-31

- Decision: Name the value `granted`.
  Rationale: `direct` is the schema's word (`direct_view`), but in the guides "direct" means a role on the publication itself, as opposed to one from its collection. This filter includes both.
  Date: 2026-12-31

- Decision: Leave `relation=any` and its default unchanged.
  Rationale: The CLI, the console's management pages and other clients rely on administrators seeing everything through it.
  Date: 2026-12-31

- Decision: Accept `granted` on collection suggestions too.
  Rationale: All three routes share one filter type. Refusing the value on one of them would need a second type for no benefit.
  Date: 2026-12-31


## Outcomes & Retrospective

(To be filled during and after implementation.)


## Context and Orientation

Hanmoto is a Haskell service that stores and serves versioned HTML publications. En is the separate authorization service it asks who may do what. En answers a "lookup": given a person and a permission, it returns the IDs of every object on which that person holds it. Hanmoto intersects those IDs with its PostgreSQL catalog and pages the result.

The schema is `config/publication.en`. For both `publication` and `collection` it defines `can_view = direct_view | policy->can_administer`. `direct_view` covers the owner, manager, editor, commenter and viewer relations, each of which may name a team's members, and for a publication also `collection->direct_view`. So `direct_view` is already the permission this plan needs. The schema does not change, and any deployment that runs collections already has it.

The filter type is `PublicationRelationFilter` in `hanmoto-api/src/Hanmoto/Api/Publication.hs`, with constructors `AnyRelation | Owned | Managed | Editable` and hand-written `ToHttpApiData` and `FromHttpApiData` instances. `hanmoto-api/src/Hanmoto/Api/OpenApi.hs` builds the schema's enum from `[minBound .. maxBound]`, so a new constructor appears there by itself. `hanmoto-api/src/Hanmoto/Collection/Api.hs` uses the same type for the collection listing and suggestions.

Two functions turn the filter into a permission. `listPublications` in `hanmoto-server/src/Hanmoto/Server/Management.hs` uses `Auth.View`, `Auth.Own`, `Auth.Manage` and `Auth.Publish`. `visibleCollections` in `hanmoto-server/src/Hanmoto/Collection/Handler.hs` does the same with `Auth.Contribute` for `Editable`. `Permission` is declared in `hanmoto-server/src/Hanmoto/Server/Authority.hs`, and `permissionName` in `hanmoto-server/src/Hanmoto/Server/En.hs` gives each one its En name. `Own`, which maps to `direct_erase`, is the precedent: a permission that exists so a listing can leave administrators out.

The tests' in-memory authorities match on every `Permission`: `granted` in `hanmoto-server/test/ManagementTest.hs` and its counterpart in `hanmoto-server/test/AssociationFixture.hs`. `hanmoto-server/test/EnAcceptance.hs` checks the adapter against a running En, and `ManagementTest.hs` runs it when `HANMOTO_TEST_EN_URL` is set.

The CLI (`hanmoto-client/app/Main.hs`) parses `--relation` for `hanmoto list` and for listing collections through the same instances. Its help strings spell the values out.

Relevant ADRs: [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) introduces administrator inheritance and keeps the `direct_*` permissions as the separate basis for ordinary roles. [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) defines listings as a catalog intersected with En lookup, filtered before paging. [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) puts collection roles inside the direct permissions. This plan follows all three.

The consumer is `mori://shinzui/hanmoto-ui/plans/15-give-readers-a-library-of-every-publication-and-collection-they-can-access`. It needs this plan complete, and then a regenerated `mori://shinzui/hanmoto-ts-client`, which that plan covers.


## Plan of Work

### Milestone 1. The filter

Add `Granted` as the last constructor of `PublicationRelationFilter`, with wire value `granted`, and extend the parse error text. Add `ViewGranted` to `Permission` in `Authority.hs`, saying in its comment that it is view access without administrator inheritance and exists for listings. Map it to `direct_view` in `permissionName`. Map `Granted` to it in `listPublications` and `visibleCollections`.

Archived rows keep their present rule: `listPublications` intersects the result with what the caller can manage. An administrator therefore sees an archived publication under `granted` when they hold any role on it, which matches what they can open.

Teach both in-memory authorities that `ViewGranted` accepts the same roles as `View` and is not among the permissions an administrator inherits, for publications and for collections. In `ManagementTest.hs`, cover these cases for publications and collections:

- An administrator with no role gets rows from `any` and an empty page from `granted`.
- After a Viewer role on one publication, `granted` returns exactly that publication. The same holds for a collection.
- A role on a collection makes its member publications appear under `granted`.
- A role held through a team counts. The fixture's `member` belongs to `team`.
- For a person who is not an administrator, `granted` and `any` return the same rows in the same order.
- `granted` combines with `q`, `collection` and paging in both directions.

Then regenerate `docs/openapi.json`. Its only change is `"granted"` in three enums.

### Milestone 2. Real providers and documentation

In `EnAcceptance.hs`, beside the existing `lookup` and `lookupCollections` assertions, check that `administrator` gets an empty set for `ViewGranted` where `View` returns objects, that a direct viewer, a collection viewer and a team member each get theirs, and that the set shrinks when the role is removed. In `tests/acceptance/standalone-management.py`, next to the `relation=owned` request, assert that the administrator's `relation=granted` page is empty and that the person's has the same three rows as the unfiltered listing.

Document the value in `docs/user/build-a-management-interface.md` (the catalog paragraph and the collections walkthrough), `docs/user/publication-api.md` ("List collections and suggest names"), `docs/user/publish-and-revise.md`, `hanmoto-client/help/publish.md` and the two `--relation` help strings in `hanmoto-client/app/Main.hs`. In the interface guide, say when to use which: `granted` for a person's own reading list, `any` for everything they may open. Update each guide's `timestamp` and add an entry with `okf log add`.

Add one sentence to ADR 010: listings can leave out administrator inheritance with `relation=granted`, which looks up `direct_view`.


## Concrete Steps

Run everything from the repository root inside `nix develop`. For M1:

```bash
cabal build all
env -u HANMOTO_TEST_EN_URL just management-test
cabal test hanmoto-server:hanmoto-server-pagination hanmoto-server:hanmoto-server-association
cabal test hanmoto-api:hanmoto-api-openapi
just openapi
just openapi-check
git diff --stat docs/openapi.json
```

Each suite reports `PASS` and `openapi-check` prints no difference.

For M2, start a disposable En with `config/publication.en` loaded, as [Operate standalone](../user/operate-standalone.md) describes, and run the adapter check against it. Then run `just share-test`, which calls `tests/acceptance/standalone-management.py --shares`, with `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER` and `EN_MIGRATE` set to the providers' binaries as that guide describes.

```bash
HANMOTO_TEST_EN_URL=http://127.0.0.1:<en-port> HANMOTO_TEST_EN_KEY=<management key> just management-test
just share-test
just cli-help-test
just docs-check
nix fmt
```

If the provider binaries cannot be built, record that in Progress and leave M2 open.

Commit at each milestone with a Conventional Commits subject and these trailers:

```text
ExecPlan: docs/plans/41-list-only-what-a-caller-s-own-roles-grant.md
Intention: intention_01mb6eksc0efa8am5hwnnt6jr5
```


## Validation and Acceptance

The plan is complete when all of these hold:

1. An administrator with no roles gets an empty page from `GET /v1/publications?relation=granted` and from `GET /v1/collections?relation=granted`, while `relation=any` still returns everything.
2. After being given Viewer on one publication, the same administrator gets exactly that publication. Given Viewer on a collection instead, they get the collection from one listing and its members from the other.
3. A person who is not an administrator gets identical pages from `granted` and `any`, including rows that reach them through a team or a collection.
4. `relation=bogus` still answers 400 `invalid_filter`.
5. The adapter returns the same sets from a real En.
6. `hanmoto list --relation granted` works, and `just openapi-check` and `just docs-check` pass.


## Idempotence and Recovery

The change is additive and only reads. There is no migration and no schema change, so rolling back means deploying the previous server. All commands can be repeated, and the tests use disposable databases.

Deploy the server before any client that sends the new value. An older server answers it with 400 `invalid_filter`.


## Interfaces and Dependencies

No new library is needed. In `hanmoto-api/src/Hanmoto/Api/Publication.hs`:

```haskell
data PublicationRelationFilter = AnyRelation | Owned | Managed | Editable | Granted
```

In `hanmoto-server/src/Hanmoto/Server/Authority.hs`, `Permission` gains `ViewGranted`, and in `hanmoto-server/src/Hanmoto/Server/En.hs`:

```haskell
permissionName ViewGranted = "direct_view"
```

`docs/openapi.json` is the contract for `mori://shinzui/hanmoto-ts-client` and `mori://shinzui/hanmoto-ui`. Updating them belongs to the console's plan, not this one.
