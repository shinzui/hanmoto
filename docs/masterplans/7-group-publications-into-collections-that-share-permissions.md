---
id: 7
slug: group-publications-into-collections-that-share-permissions
title: "Group publications into collections that share permissions"
kind: master-plan
created_at: 2026-12-23T21:21:05Z
intention: "intention_01majca33yepssqj61be8tjj9c"
provenance:
  created_by:
    model: "claude-fable-5-2"
    harness: "claude-code"
    at: 2026-12-23T21:21:05Z
  reviews:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:14:26Z
      verdict: "changes-requested"
      note: "Define how inherited reads, deletion and recovery agree across En and PostgreSQL. Reconcile the EP-35 gate with EP-38 M1 and coordinate schema and test changes with EP-34."
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:39:23Z
      mode: "update"
      note: "Align the authorization gate, EP-34 coordination, stable inherited reads and recovery across all five plans. Link proposed ADR 022."
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:45:09Z
      mode: "implement"
      note: "Coordinate collection work starting with the live En gate."
---

# Group publications into collections that share permissions

This MasterPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.


## Vision & Scope

Today every Hanmoto permission is granted on one publication. A role is a relationship in En, the authorization service (mori://shinzui/en), on a single `publication` object, and nothing groups publications. A team that keeps forty related pages must be granted a role on each of them, and a page published tomorrow starts with no audience but its owner. The initial specification expected a containing object to solve this. It lists a provisional `parent` relation in §7.1 and the open decision "Parent objects" in §12 of [docs/initial-spec.md](../initial-spec.md), and it never chose the container.

After this initiative a *collection* exists. A collection is a Hanmoto object with a title, an optional description, one owner, and the same five roles a publication has: owner, manager, editor, commenter and viewer. A publication belongs to at most one collection. Whoever holds a role on a collection holds that role on every publication in it, in addition to any role granted on the publication itself. Granting a team Viewer on a collection opens every page in it to that team, and a page published into the collection is readable by them as soon as it exists. Ownership does not flow down. Erasing a publication and transferring its ownership stay with the publication's own owner and the deployment administrator.

The management API serves the whole feature, so the web console mori://shinzui/hanmoto-ui can build screens for it from the OpenAPI document and the interface guide. `/v1/collections` creates, lists, shows, renames and deletes collections, lists and changes their role holders, transfers their ownership, and pages their activity. `/v1/publications/{publication}/collection` places a publication in a collection, moves it and removes it. `GET /v1/publications` filters by collection, and every publication summary names its collection. The `hanmoto` CLI gets one command for each of those routes, so the CLI and the API offer the same collection functions. The CLI also gets the publication role commands requested by [IR-6](../improvement-requests/manage-publication-roles-with-the-cli.md), because collection role commands need the same code and a CLI that can change inherited access but not direct access would be confusing.

To see it working against a disposable stack with real Shomei and En: a person creates a collection, grants a second person Viewer on it, and publishes a page into it. The second person, who holds no role on that page, lists it in `GET /v1/publications`, opens it, and is refused when they try to retitle it. The owner removes the page from the collection, and the second person's next request for it is denied.

### Validation of the request

The request was to "support the concept of a collection which contains multiple publications that share the same permission", to expose it in the API for `hanmoto-ui`, and to keep the CLI and API at the same functionality. It was checked on 2026-12-23 against this repository's code and ADRs, the initial specification, En's source at commit `7ba0a8e`, and the two consumer repositories. The request is sound, and it can be built with what exists. Nothing in the ADR corpus forbids it, and it settles a decision the specification left open. The findings below shaped the plan.

- **En supports the mechanism.** An arrow term `relation->permission` may target a permission on the related object, and the related object's permission may itself contain an arrow, so `publication -> collection -> publication_policy` works in `check`. En's `lookup` follows arrows and `team#member` usersets and is documented to agree with `check`. `relationships/query` can list tuples by subject, which finds a collection's member publications. Writes are atomic per request and idempotent. Hanmoto already relies on one arrow, `policy->can_administer` ([ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md)).
- **"Share the same permission" was ambiguous in three ways.** Whether a publication may be in several collections, whether collection roles add to or replace per-publication roles, and whether ownership is shared. The first two were put to the initiative's owner, who chose at most one collection and additive roles. The third is decided here: ownership is not inherited. The Decision Log records all three.
- **The audit distinction is easy to break.** Hanmoto marks an act `administrative` when the caller passes `can_<name>` but not `direct_<name>` ([ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md)). If collection terms were added only to `can_*`, every act by an ordinary collection manager would be recorded as an administrator's. If they pointed at the collection's `can_*`, an administrator would count as holding direct authority on every collected publication. The collection terms must sit inside the publication's `direct_*` permissions and point at the collection's `direct_*` permissions.
- **En cannot limit a publication to one collection.** A relation has no cardinality. Hanmoto enforces the rule with a primary key in PostgreSQL and by serializing membership changes per publication. A second link written straight into En by an operator would widen access, and Hanmoto would not show it.
- **Listings get more expensive.** Every listing asks En for the caller's full visible set before the first page ([ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)). One Viewer grant on a large collection now adds its whole membership to that set. En's own guidance warns against live lookup at thousands of objects, its default deadline is 3 seconds, and Hanmoto treats a repeated truncated page as an outage. EP-35 measures a 1,000-publication collection against a real En before any collection feature depends on it. EP-38 M1 can proceed independently.
- **The CLI cannot manage roles at all today.** [IR-6](../improvement-requests/manage-publication-roles-with-the-cli.md) asked for publication role commands on 2026-12-17 and is still proposed. Parity for collections therefore needs role plumbing the CLI lacks. The owner chose to deliver IR-6 here.
- **Reaching the console takes three manual steps.** `docs/openapi.json` is copied into mori://shinzui/hanmoto-ts-client at a pinned Hanmoto commit, the client is regenerated, and a built copy is vendored into mori://shinzui/hanmoto-ui. The pin is already behind: it lacks `setPublicationAnalytics` and `getRevisionThumbnail`. The console also runs its tests against a fake Hanmoto that will need the new routes. This initiative delivers the contract and the guide. The console's screens are planned in its own repository.
- **Two schemas describe publications.** Kikan-En (mori://shinzui/kikan-en) has its own `hanmoto_publication` object with different relations and no inheritance, delivered by mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6. No Hanmoto deployment uses it. Labs runs this repository's `config/publication.en` as the En tenant `hanmoto`. Collections therefore need no Kikan-En change to ship, and a Kikan deployment would need its own request there.
- **The word is already used loosely.** [docs/user/publication-api.md](../user/publication-api.md) says "The publication ID identifies the collection", meaning a publication's set of revisions, and the analytics text uses "collection" for data gathering. EP-39 rewords both.

### Scope

Included: the `collection` object in the standalone En schema and the authorization port; collection storage, lifecycle, roles, ownership transfer and activity; membership of publications, including publishing straight into a collection; listing by collection; the inherited role holders of a publication; the OpenAPI document and Hurl checks; CLI commands for all of it and for publication roles; the interface guide, API reference, operator runbook and capability entry; and an acceptance run against real Shomei and En.

Excluded: nested collections; a publication in more than one collection; inheriting erasure, ownership transfer or the `owned` listing filter from a collection; archiving a collection; collection facts in the `hanmoto.v1` event family, because [ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md) keeps role changes in Hanmoto's audit; an administrator-only collection listing; collection screens in the built-in member console under `hanmoto-server/viewer/`; changes to mori://shinzui/hanmoto-ts-client, mori://shinzui/hanmoto-ui and mori://shinzui/kikan-en; carrying out the Labs rollout; and CLI commands for API areas this initiative does not touch, such as archive, erase, labels and the administrator listings.


## Decomposition Strategy

The work is split by functional concern into five child plans. Each leaves behind a behavior that can be observed on its own.

EP-35 changes who is allowed to do what. It adds the `collection` object to the En schema, extends the authorization port and its En adapter, and proves against a real En that a role on a collection reaches the publications linked to it. It comes first because every collection operation depends on that behavior, and because it is the only part that could fail for reasons outside this repository. EP-36 makes collections exist as a resource: their storage, their routes, their roles and their audit. EP-37 connects publications to collections and changes the publication routes that must show the connection. EP-38 gives the CLI a command for each route. EP-39 proves the whole feature with real providers and writes the documents interface builders and operators need. This is the split [MasterPlan 2](2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md) used: an early authorization gate, resource plans, and a closing plan for the guide and the live proof.

Three alternatives were rejected. A single ExecPlan would hide the En gate inside a long plan and would let nobody start the CLI's publication role commands, which depend on nothing here. Splitting by package (API, server, core, client) would leave no plan with an observable behavior until the last one. Folding membership (EP-37) into the collection resource (EP-36) was considered, since a collection with no publications is of little use. They stay separate because EP-36 is already the largest plan, and because EP-37 changes existing publication routes, the catalog and erasure, which carry a different risk from adding new routes.

A second Keiro aggregate for collections was also rejected. A publication is event-sourced because its revision history is the product ([ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md)). A collection has no such history. Its title and description are erasable descriptive data, which ADR 003 keeps out of events, and its roles and membership are En relationships, which Hanmoto already journals in PostgreSQL before the En write ([ADR 005](../adr/005-gate-management-on-publication-authority.md)). Collections therefore use application tables and an intent journal, like publication roles and project associations.

The local ADR corpus (`docs/adr/001` to `021`) was scanned, and these records constrain the initiative.

- [ADR 005](../adr/005-gate-management-on-publication-authority.md): En decides every permission. A role change is journaled before the En write, retried under a stable key, and serialized per publication. Collection roles and membership follow the same rule.
- [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md): administrators inherit through `policy->can_administer`, `direct_*` permissions keep ordinary authority separate for the audit, publishing is never inherited by administrators, and a schema change reaches En before the server that needs it.
- [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md): listings intersect En lookup with a PostgreSQL catalog and page by keyset. The collection listing and the collection filter do the same.
- [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md): role holders are read from En with one query per role and En's own cursors. Collection role holders and inherited role holders follow it.
- [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) and [ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md): descriptive rows are removable, erasure removes them, and each activity row has a source key unique within its subject so retries converge.
- [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md): every management error is a problem document whose `code` comes from the catalog in `hanmoto-api/src/Hanmoto/Api/Result.hs`.
- [ADR 015](../adr/015-associate-publications-with-canonical-mori-projects.md): the precedent for a one-to-one link from a publication to a container, where a first link needs less authority than a move.
- [ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md): ownership transfers and role changes stay out of the public `hanmoto.v1` facts.
- [ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) and [ADR 020](../adr/020-keep-cli-discovery-and-assist-outside-management.md): CLI commands resolve their deployment before authenticating, and help topics are embedded and work offline.

[ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) proposes the collection policy and recovery rules. EP-35 tests that proposal against a real En and records the outcome. No cross-repository ADR applies. En source paths are relative to mori://shinzui/en pending artifact-level handles.


## Exec-Plan Registry

| # | Title | Path | Hard Deps | Soft Deps | Status |
|---|-------|------|-----------|-----------|--------|
| 35 | Inherit publication roles from an En collection relation | [docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md](../plans/35-inherit-publication-roles-from-an-en-collection-relation.md) | None | None | Complete |
| 36 | Create and govern collections through the management API | [docs/plans/36-create-and-govern-collections-through-the-management-api.md](../plans/36-create-and-govern-collections-through-the-management-api.md) | EP-35 | None | Complete |
| 37 | Place publications in collections and list them by collection | [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](../plans/37-place-publications-in-collections-and-list-them-by-collection.md) | EP-35, EP-36 | None | Complete |
| 38 | Manage collections and roles from the Hanmoto CLI | [docs/plans/38-manage-collections-and-roles-from-the-hanmoto-cli.md](../plans/38-manage-collections-and-roles-from-the-hanmoto-cli.md) | M1: none. M2: EP-36. M3: EP-37 | None | Complete |
| 39 | Prove collection journeys against real providers and document them for interface builders | [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](../plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md) | EP-37, EP-38 | None | Complete |

Status values: Not Started, In Progress, Complete, Cancelled.
Hard Deps and Soft Deps reference other rows by their # prefix (e.g., EP-1, EP-3).
A whole-child hard dependency requires that child to be Complete. If only a milestone's
accepted output is needed, name it explicitly (e.g., EP-1 M1) and explain it below.


## Dependency Graph

EP-35 has no prerequisite. Its first milestone is a gate. If a real En does not carry a collection role through `check`, `batch-check` and `lookup` to a linked publication, or cannot return a 1,000-publication collection within its default deadline, pause collection work and revisit the design. EP-38 M1 may start or continue independently because publication roles already exist. The rest of EP-35 extends the authorization port and the in-process test authority that every later plan uses.

EP-36 needs all of EP-35. Its handlers call the new port functions to write a collection's ownership tuples, to check and list by collection permission, to read role holders, and to release a deleted collection's members. Its tests use the extended fake authority in `hanmoto-server/test/ManagementTest.hs`.

EP-37 needs EP-35 and EP-36. From EP-35 it takes the `JoinCollection` and `LeaveCollection` relation changes and the inheritance itself. From EP-36 it takes the tables `hanmoto.collections` and `hanmoto.collection_members`, the collection fence, the collection activity writer, the problem codes, and a way to create the collections its tests need.

EP-38 depends milestone by milestone. Its first milestone, the publication role commands of IR-6, uses routes that exist today and can start at once, in parallel with EP-35. Its second milestone drives the `/v1/collections` routes and needs EP-36 complete. Its third drives the membership routes, the collection filter and the inherited role listing, and needs EP-37 complete.

EP-39 needs EP-37 and EP-38. Its live journey exercises membership through the API and the CLI, and its documents describe both.

The simple order is EP-35, EP-36, EP-37, EP-38, EP-39. Two things can run beside it: EP-38 M1 at any time, and EP-38 M2 as soon as EP-36 is complete, while EP-37 is in progress. No other interleaving is needed.

[EP-34](../plans/34-manage-deployment-membership-with-the-hanmoto-cli.md) owns deployment enrollment. It may land in either order. EP-35 owns the collection edits to `config/publication.en`, `Authority.hs`, `En.hs`, `EnAcceptance.hs` and the management fixture. Preserve EP-34's policy terms, port fields and tests. EP-36 owns the first collection entries in the OpenAPI generator, tests and Hurl workspace, and EP-37 extends them. Keep the member routes and regenerate the combined document. EP-38 merges the CLI parser, help and acceptance cases and points guidance at `hanmoto members check` when available. Whoever integrates second reruns both En scenarios on the combined schema, the in-process management suite, OpenAPI checks and CLI help and assist tests. Neither initiative depends on the other's unshipped routes.


## Integration Points

Each shared artifact below has one owning plan. A later plan consumes what the owner defined and changes it only by recording the change here and in its own Decision Log. Names in this section are the contract between the child plans. A child plan that finds a name unworkable changes it here first.

### The En schema, owned by EP-35

`config/publication.en` gains one object type and one relation, and six existing publication permissions gain one term each. En's schema language has no comments and wants each declaration on one line.

```text
object collection {
  relation owner: person, team#member
  relation manager: person, agent, team#member
  relation editor: person, agent, team#member
  relation commenter: person, agent, team#member
  relation viewer: person, agent, team#member
  relation policy: publication_policy
  permission direct_erase = owner
  permission can_erase = direct_erase | policy->can_administer
  permission direct_manage = owner | manager
  permission can_manage = direct_manage | policy->can_administer
  permission can_publish = owner | manager | editor
  permission can_contribute = can_publish | policy->can_administer
  permission direct_view_history = owner | manager | editor
  permission direct_view = owner | manager | editor | commenter | viewer
  permission can_view = direct_view | policy->can_administer
  permission direct_share_internal = owner | manager
  permission direct_share_external = owner | manager
}
```

On `publication`, add `relation collection: collection` and extend these permissions. Every other publication line stays as it is, including `direct_erase = owner`.

```text
  permission direct_manage = owner | manager | collection->direct_manage
  permission can_publish = owner | manager | editor | collection->can_publish
  permission direct_view_history = owner | manager | editor | collection->direct_view_history
  permission direct_view = owner | manager | editor | commenter | viewer | collection->direct_view
  permission direct_share_internal = owner | manager | collection->direct_share_internal
  permission direct_share_external = owner | manager | collection->direct_share_external
```

The arrows point at the collection's `direct_*` permissions and at its `can_publish`, never at its `can_*` permissions. That keeps an administrator's authority from being mistaken for a role. The collection permissions mean: `can_view` reads the collection, `can_contribute` puts a publication into it, `can_manage` renames it and changes its roles, and `can_erase` deletes it and transfers its ownership. The collection's `direct_view_history` and the two `direct_share_*` permissions exist only as arrow targets.

### The authorization port, owned by EP-35

`hanmoto-server/src/Hanmoto/Server/Authority.hs` and its adapter `hanmoto-server/src/Hanmoto/Server/En.hs` gain the following. Existing fields keep their types, so no current call site changes.

```haskell
-- hanmoto-core/src/Hanmoto/Publication/Identity.hs
type CollectionId = KindID "col"

-- hanmoto-server/src/Hanmoto/Server/Authority.hs
data Permission = ... | Contribute
data Resource = ... | ExistingCollection !CollectionId
data RelationChange = ... | JoinCollection !CollectionId | LeaveCollection !CollectionId

data Authority = Authority
  { ...
    lookupCollections :: !(Principal -> Permission -> IO (Either AuthorityFailure (Set CollectionId))),
    changeCollectionRelations :: !(CollectionId -> Text -> [RelationChange] -> IO (Either AuthorityFailure ())),
    readCollectionRoles :: !(CollectionId -> Relation -> PageRequest -> IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))),
    holdsDirectlyOn :: !(Principal -> Permission -> Resource -> IO (Either AuthorityFailure Bool)),
    releaseCollectionMembers :: !(CollectionId -> IO (Either AuthorityFailure [PublicationId])),
    clearCollection :: !(CollectionId -> IO (Either AuthorityFailure ()))
  }
```

On a collection, `View`, `Contribute`, `Manage` and `Erase` map to `can_view`, `can_contribute`, `can_manage` and `can_erase`, and `Own` maps to `direct_erase`. Their direct forms are `direct_view`, `can_publish`, `direct_manage` and `direct_erase`. `changeCollectionRelations` accepts `PutRelation`, `RemoveRelation` and `LinkPolicy` and writes them on the collection object. `JoinCollection` and `LeaveCollection` are accepted only by the existing `changeRelations` and write or delete the tuple `publication:<id>#collection@collection:<id>`. A move is one call holding both, so En applies it atomically. `releaseCollectionMembers` deletes one page of at most 100 member links found by subject and returns the publications released, and the caller repeats it until the list is empty. `clearCollection` deletes every tuple whose object is the collection. `RelationChange` is stored as JSON in `hanmoto.publication_role_intents`, so the two constructors must be added without changing how the existing three are encoded.

EP-35 also extends the fake authority in `hanmoto-server/test/ManagementTest.hs` so collection roles and member links seeded in a test produce the same decisions as the schema. EP-36 and EP-37 write their in-process tests against it and extend it only for behavior EP-35 could not anticipate.

### Storage, owned by EP-36 with one migration from EP-37

New migrations go in `hanmoto-migrations/migrations/application/` and its `manifest`. Each takes the next free number when it is written (0020 on 2026-12-23). EP-36 adds one migration with four tables.

```text
hanmoto.collections         collection_id PK, title, description, status (active | deleted), owner,
                            created_by, created_at, updated_at
hanmoto.collection_members  publication_id PK, collection_id (indexed), added_by, added_at
hanmoto.collection_intents  one row per collection mutation: collection_id, actor, operation_key,
                            fingerprint, intent, result, created_at, completed_at;
                            at most one unfinished row per collection
hanmoto.collection_activity activity_id, collection_id, source_key (unique per collection),
                            recorded_at, kind, actor, agent_session, administrative, details
```

`collection_members.publication_id` being the primary key is what limits a publication to one collection. A deleted collection keeps its row as a tombstone with a null title and description, so its identifier is never reused. Collection activity kinds are `created`, `renamed`, `role_changed`, `owner_transferred`, `publication_added`, `publication_removed` and `deleted`. Every recorded activity moves the collection's `updated_at`.

EP-36 owns the modules that read and write these tables: `Hanmoto.Collection.Store` and `Hanmoto.Collection.Activity` in `hanmoto-core`, and `Hanmoto.Server.CollectionJournal` in `hanmoto-server`. For EP-37 it exposes, as `Hasql.Transaction` values that the erasure path in `hanmoto-core` can call, `readMembership`, `putMembership`, `deleteMembership`, `releaseMembers` and `recordCollectionActivity`. EP-37 may add readers to `Hanmoto.Collection.Store` and does not change these. EP-37 adds one migration that widens the `kind` check on `hanmoto.publication_activity` to admit `collection_changed`, creates `hanmoto.collection_link_cleanup` for durable post-erasure unlinks, and adds that kind to `Hanmoto.Publication.Activity`.

### Journals and locks, split between EP-36 and EP-37

EP-36 defines the collection journal and the collection fence. Every collection mutation reserves a row in `hanmoto.collection_intents` before it writes to En, matches replays by collection, actor, key and a fingerprint covering the operation kind and payload, and finishes an unfinished intent before starting another on the same collection. The fence is a PostgreSQL advisory lock keyed `hanmoto:collection:<id>`, taken exclusively by collection mutations and in shared mode by membership changes.

EP-37 journals membership changes in the existing `hanmoto.publication_role_intents` through `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs`, because a membership change is a relationship change on the publication. The transaction that finishes such an intent also writes the membership row, a `collection_changed` entry in the publication's activity, and a `publication_added` or `publication_removed` entry in each affected collection's activity. It must not record `role_changed` for these intents, and `backfillRelatedActivity` in `hanmoto-core/src/Hanmoto/Publication/Activity.hs` must skip them.

Take shared collection fences in ascending identifier order before the publication role fence. EP-37 uses this order for changes, erasure and each inherited role page. Revalidate membership under the locks. Refuse an unresolved read with 503 before listing principals. Recheck management after settling earlier role changes. An authenticated retry of an exact membership operation can recover its own receipt even after removing its own authority.

EP-36 checks both ends of unfinished membership intents under the exclusive collection fence. A conflict returns 409 `collection_conflict` before reserving deletion. Release the lock so EP-37 can settle the intent. Once deletion is reserved, EP-37 blocks new changes involving that collection, including departures, until deletion releases its members. A move can never finish against a tombstone.

EP-37 commits membership removal, collection activity and a durable unlink job with publication erasure. Only after commit does it remove the En link. Each 30-second pass in `hanmoto-server/app/Standalone.hs` retries unfinished deletes (EP-36), or settles membership intents and drains unlink jobs (EP-37). Membership changes advance collection update times only.

EP-37 compares the original creation receipt and collection fingerprint before testing current target access. EP-38 discards private state only for a definitive initial collection refusal. A resumed or uncertain publish retains its original identity and keys. EP-39 proves recovery with lost responses and changed access.

### The wire contract

The routes, their owners and the authority each requires. "Fresh" means a check made for this request with full consistency, as existing mutations do.

| Route | operationId | Owner | Authority |
|---|---|---|---|
| `GET /v1/collections` | `listCollections` | EP-36 | En lookup on `collection`, intersected with `hanmoto.collections` |
| `PUT /v1/collections/{collection}` | `createCollection` | EP-36 | `can_create` on `publication_policy:hanmoto` |
| `GET /v1/collections/{collection}` | `getCollection` | EP-36 | `can_view` |
| `PATCH /v1/collections/{collection}` | `renameCollection` | EP-36 | fresh `can_manage` |
| `DELETE /v1/collections/{collection}` | `deleteCollection` | EP-36 | fresh `can_erase` |
| `GET /v1/collections/{collection}/roles/{role}` | `listCollectionRoles` | EP-36 | `can_manage` |
| `PUT /v1/collections/{collection}/roles` | `setCollectionRole` | EP-36 | fresh `can_manage` |
| `PUT /v1/collections/{collection}/owner` | `transferCollectionOwner` | EP-36 | fresh `can_erase` |
| `GET /v1/collections/{collection}/activity` | `listCollectionActivity` | EP-36 | `can_manage` |
| `PUT /v1/publications/{publication}/collection` | `setPublicationCollection` | EP-37 | fresh `can_manage` on the publication and fresh `can_contribute` on the target collection |
| `DELETE /v1/publications/{publication}/collection` | `clearPublicationCollection` | EP-37 | fresh `can_manage` on the publication |
| `GET /v1/publications/{publication}/collection/roles/{role}` | `listInheritedPublicationRoles` | EP-37 | fresh `can_manage` on the publication under stable membership |
| `GET /v1/publications?collection=…` | `listPublications` | EP-37 | unchanged; the filter narrows the caller's visible set |
| `PUT /v1/publications/{publication}` with `collection` | `createPublication` | EP-37 | `can_create` and fresh `can_contribute` on the collection |

Collections are created the way publications are: the client chooses a fresh `col_` TypeID and sends an `Idempotency-Key`. Every mutating route above takes `Idempotency-Key`. Fresh checks govern new work. Exact replays return only the authenticated actor's matching result. List routes use the Relay page envelope with a default of 20 and a maximum of 100. The collection listing accepts `relation=any|owned|managed|editable` and `q`, and sorts by `updatedAt` descending then identifier ascending.

The JSON shapes, by example:

```text
CollectionDraft          {"title": "Board reviews", "description": null}
CollectionSummary        {"collection": "col_…", "title": "Board reviews", "description": null,
                          "owner": "user_…", "createdAt": "…", "updatedAt": "…", "publicationCount": 12}
CollectionDetail         {"summary": CollectionSummary, "capabilities": ["view", "contribute", "manage", "delete"]}
CollectionResult         {"collection": "col_…", "changed": true}
CollectionActivityEntry  {"activity": "…", "kind": "role_changed", "recordedAt": "…", "actor": "user_…",
                          "agentSession": null, "administrative": false, plus the kind's own fields}
CollectionRef            {"collection": "col_…", "title": "Board reviews"}
CollectionMembership     {"collection": "col_…"}
MembershipResult         {"publication": "pub_…", "collection": "col_…", "changed": true}
```

Collection role routes reuse `RoleRequest`, `TransferOwnership` and `RoleAssignment` from `hanmoto-api/src/Hanmoto/Api/Publication.hs` unchanged. EP-36 defines the first five shapes and the collection routes in a new module `hanmoto-api/src/Hanmoto/Collection/Api.hs`, mounts them in `hanmoto-api/src/Hanmoto/Api.hs` as `collections`, and adds `collectionClient` to `hanmoto-client/src/Hanmoto/Client.hs`. EP-37 defines the last three shapes in `hanmoto-api/src/Hanmoto/Api/Publication.hs`, because `Hanmoto.Collection.Api` imports that module and the reverse import would be a cycle. EP-37 adds `collection`, a nullable `CollectionRef`, to `PublicationSummary`, and an optional `collection` to `PublicationDraft` that is honored on create and refused on retitle. A `CollectionRef` carries a null `title` when the caller cannot view the collection. `MembershipResult.collection` is null after a removal. EP-37 also adds the same nullable `collection` to `AdminPublicationSummary` in `hanmoto-api/src/Hanmoto/Administration/Api.hs`, which is a separate type, and the optional fields `collection` and `previousCollection` to the publication `ActivityEntry` for the new kind `collection_changed`.

Collection routes answer 404 `collection_unavailable` to a caller who cannot view the collection and 403 `permission_denied` to one who can view it but lacks the route's permission. Publication routes keep today's behavior, which answers 403 `permission_denied` to a caller with no access.

`GET /v1/session` reports the capability `create_collection` when the caller holds `can_create` (EP-36). Clients already ignore capability names they do not know.

### The problem catalog, owned by EP-36

EP-36 adds four codes to `problemCatalog` in `hanmoto-api/src/Hanmoto/Api/Result.hs`: `collection_id` (400, malformed identifier), `collection_unavailable` (404, absent, deleted or not visible to the caller), `collection_exists` (409, the identifier is taken by a different request) and `collection_conflict` (409, the collection changed state during the request). EP-37 reuses them. A caller who can see a collection but may not contribute to it receives the existing `permission_denied`.

### The OpenAPI document and the Hurl workspace

Each plan that adds a route adds its entry to `operationIds` in `hanmoto-api/src/Hanmoto/Api/OpenApi.hs` and to `servedPaths`, and for a list route to `pageOperations`, in `hanmoto-api/test/OpenApiTest.hs`, validates its new shapes there, and regenerates `docs/openapi.json` with `just openapi`. Each adds its own fragment under `tests/api/` and registers it in `hurl-workbench.dhall`: `collections.hurl` from EP-36 and `collection-membership.hurl` from EP-37. EP-39 adds the journey `tests/api/journeys/collections.hurl` and extends `tests/acceptance/interface-workflows.py`.

### Publication-side code, owned by EP-37

EP-37 alone changes `hanmoto-core/src/Hanmoto/Publication/Catalog.hs` (the collection filter and the joined collection identifier), the erasure path in `hanmoto-core/src/Hanmoto/Publication/Store.hs` (erasure atomically removes membership and queues the En unlink), `createPublication`, the listing and the erase handler in `hanmoto-server/src/Hanmoto/Server/Management.hs`, and the role journal in `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs`, whose stored result becomes untyped JSON so it can hold a `MembershipResult` as well as a `MutationResult`. EP-36 touches `Management.hs` only to export `Operation`, `actor` and `roleAssignment`, and `Hanmoto.Api.Publication` only to export `Retriable`. EP-37 also updates every existing construction of `PublicationDraft` and `PublicationSummary`, including the one in `hanmoto-client/app/Main.hs`, so the build stays green before EP-38 adds its flags.

### The CLI, owned by EP-38

EP-38 owns `hanmoto-client/app/Main.hs` for this initiative, the help topic `hanmoto-client/help/collections.md` and its registration in `hanmoto-client/app/Help.hs`, the role text in `hanmoto-client/help/share.md`, `agents/skills/hanmoto-publish/SKILL.md`, and the checks in `hanmoto-server/test/CliAcceptance.hs`. The command tree is:

```text
hanmoto roles list|grant|revoke --publication PUB …        (IR-6; list takes --inherited)
hanmoto collection create|list|show|rename|delete
hanmoto collection roles list|grant|revoke COLLECTION …
hanmoto collection transfer COLLECTION --owner PRINCIPAL
hanmoto collection activity COLLECTION
hanmoto collection add COLLECTION --publication PUB
hanmoto collection remove --publication PUB
hanmoto list --collection COLLECTION
hanmoto publish … --collection COLLECTION                   (only when the publish creates the publication)
```

EP-38 also adds an optional `collection` to the saved publish intent in `hanmoto-client/app/Repository.hs`, and changes one call site in `hanmoto-server/test/ManagementTest.hs` so `exerciseCli` can count recorded role changes.

IR-6 is closed in two steps. EP-38 sets it to `in-progress` and proves in-process what an in-process server can: listing, revocation, refusal with guidance, and a safe retry. Two of its verifications need the recipient's own session through real Shomei and En, so EP-39's live journey proves those and EP-39 marks IR-6 completed.

### Documents and the ADR

EP-35 owns validation of [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) and its acceptance after the En gate. EP-36 and EP-37 amend it in the same change if what they build differs. EP-39 owns `docs/user/publication-api.md`, `docs/user/build-a-management-interface.md`, `docs/user/operate-standalone.md`, `docs/user/deploy-on-nagare.md` and the new entry in `docs/capabilities/`.

### Early checks between producers and consumers

- En and the schema: EP-35 M1 runs `hanmoto-server/test/EnAcceptance.hs` against a real En before any handler exists. It is the gate named in Progress.
- The port and En's write validation: EP-35 M2 exercises every new port function against the same En, so EP-36 never meets an En request shape for the first time.
- The API and the CLI: EP-38 extends `CliAcceptance`, which drives the built `hanmoto` binary against the in-process server.
- The API and the console: `OpenApiTest` validates every new shape against the generated schema. EP-39 hands the regenerated `docs/openapi.json` to mori://shinzui/hanmoto-ts-client, whose pin must name a pushed Hanmoto commit, and lists for mori://shinzui/hanmoto-ui the routes its fake Hanmoto needs.


## Progress

2026-12-25 — All five child plans and both gates passed. EP-39 closed IR-6 and recorded the schema handoff.

- [x] The En gate (EP-35 M1): against a real En with the edited schema, a subject holding only a collection role is allowed on a linked publication by `check` and `batch-check`, the publication appears in `lookup`, an administrator is denied the publication's `direct_manage`, and a lookup across a 1,000-publication collection finishes within En's default deadline. The En commit and the measured time are recorded in EP-35.
- [x] The live journey (EP-39 M1): with real Shomei and En, the scenario in Vision & Scope passes through the API and through the CLI.


## Surprises & Discoveries

Found while drafting the child plans on 2026-12-23, before any implementation.

- `postProvider` in `hanmoto-server/src/Hanmoto/Server/ProviderHttp.hs` maps non-200 replies to `AuthorityUnavailable`. EP-36 rejects agent owners before calling En. With the previous schema, collection creation and listing answer 503, while a detail request without an active row answers 404. EP-35 tests schema checks separately from relationship filters, which can return empty results. EP-39 verifies the handler responses.
- A batch check hides the same failure. En reports a pair it cannot evaluate as denied, so a capability computed with `checkMany` reads as absent when the schema is missing, where a single check reads as an outage.
- Collections and publications differ in how they refuse. Existing publication handlers answer 403 `permission_denied` even for a publication that does not exist. The collection routes answer 404 `collection_unavailable` to anyone who cannot view the collection. Both are kept, and the interface guide in EP-39 states the difference.
- Once a delete has cleared a collection's tuples, nobody passes an En check on it, administrators included, because the policy link is gone too. An interrupted delete could therefore never be resumed by an authorized request. EP-36 replays a caller's own journaled delete before any check and adds a background pass, and EP-37 refuses to place a publication in a collection with an unfinished delete.
- A refused role change looks the same on the wire whether the caller lacks `manage`, the principal is malformed, or the recipient is not a deployment member. IR-6 wants the CLI to tell these apart. EP-38 reads the caller's capabilities after a refusal and adds guidance to its error output, with no server change.
- The role journal's stored result is typed as a `MutationResult`. EP-37 loosens it to JSON so a membership change can store a `MembershipResult`, which touches `changeRole` and `applyRole`.
- `publish --collection` could strand a worktree, because the CLI saves its pending operation before the create request and clears it only on `current_conflict`. EP-38 clears it for a definitive first-attempt refusal and preserves uncertain retries. EP-39 proves both in `tests/acceptance/repository-publish.py`.


## Decision Log

Record material decomposition or coordination decisions that affect dependencies,
interfaces, acceptance, or the path future contributors should follow.

- Decision: A publication belongs to at most one collection.
  Rationale: Chosen by the initiative's owner. With one collection, "the collection's permission" has one meaning, publication detail names one collection, and a move is a single atomic En write. It mirrors the rule that a publication is associated with one Mori project ([ADR 015](../adr/015-associate-publications-with-canonical-mori-projects.md)). Allowing several later only relaxes a PostgreSQL key and changes one field to a list; the En tuples already permit it.
  Date: 2026-12-23.

- Decision: Collection roles add to a publication's own roles and never replace them.
  Rationale: Chosen by the initiative's owner. It is what the specification's `parent` relation described, and it is what En's union of arrow terms computes. Replacement would make adding a publication destructive, since existing grants would have to be removed, and would need exclusions En evaluates per candidate in `lookup`. Guest links and direct grants keep working unchanged.
  Date: 2026-12-23.

- Decision: Deliver the publication role commands of IR-6 in this initiative, as EP-38 M1.
  Rationale: Chosen by the initiative's owner. Collection role commands need the same principal parsing, role names, idempotency keys and failure guidance. Shipping only the collection half would leave a CLI that can change inherited access and cannot change or explain direct access.
  Date: 2026-12-23.

- Decision: A collection gives its role holders the matching role on member publications, and gives nobody ownership. `direct_erase` on a publication stays `owner` alone, so erasing a member publication, transferring its ownership and the `relation=owned` listing filter are unaffected by collections. A collection's owner acts as a manager of its publications.
  Rationale: Erasure is irreversible and ownership is the one authority a publication's owner cannot get back if a container can override it. Keeping it local also means placing a publication in a collection never hands away more than its managers could already grant role by role. The term `collection->direct_erase` can be added later without stranding tuples.
  Date: 2026-12-23.

- Decision: The publication's collection terms sit inside its `direct_*` permissions and point at the collection's `direct_*` permissions and `can_publish`.
  Rationale: [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) records an act as administrative when the caller lacks the `direct_*` form. A collection manager is using an ordinary role and must not be recorded as an administrator, and an administrator must not be recorded as holding a role through every collection.
  Date: 2026-12-23.

- Decision: Placing an existing publication in a collection, or moving it, needs `can_manage` on the publication and `can_contribute` on the target collection. Removing it needs `can_manage` on the publication. Creating a publication directly in a collection needs `can_create` and `can_contribute` on the collection.
  Rationale: Membership widens the publication's audience and gives the collection's managers control of it, which is what a publication manager can already do one grant at a time, so `can_manage` is the matching authority. An editor cannot widen an audience today and still cannot. At creation there is no earlier audience to protect, and an agent publishing for its accountable owner must be able to publish into a collection it was given a role on, so the weaker rule applies there, as it does for a first project association under [ADR 015](../adr/015-associate-publications-with-canonical-mori-projects.md). A collection manager holds inherited `can_manage` on member publications and can therefore remove them.
  Date: 2026-12-23.

- Decision: Collections are stored in application tables with an intent journal. They are not a second Keiro aggregate, and they produce no `hanmoto.v1` facts.
  Rationale: See Decomposition Strategy. A collection has no history that is a product, its descriptive fields are erasable, and its roles and membership are En relationships that [ADR 005](../adr/005-gate-management-on-publication-authority.md) already journals in PostgreSQL. [ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md) keeps role changes out of the public facts, and membership is a role change in effect.
  Date: 2026-12-23.

- Decision: Whoever may create publications may create collections. The session reports this as a separate capability, `create_collection`.
  Rationale: A new En relation for collection creators would add an operator step for no present need. A separate capability name lets a later split happen without breaking clients.
  Date: 2026-12-23.

- Decision: Deleting a collection releases its publications and never erases them.
  Rationale: Deletion removes shared access. Destroying content is a separate act that each publication's owner must take. A released publication keeps its own roles.
  Date: 2026-12-23.

- Decision: A publication manager can list the role holders the publication inherits, through `GET /v1/publications/{publication}/collection/roles/{role}`, without holding any role on the collection. A publication summary shows the collection's title only to a caller who can view the collection.
  Rationale: A manager must be able to answer "who can open this page". `RoleAssignment` cannot say where a role came from, and [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md) pages each En query with En's own cursors, so inherited holders are a separate listing and not a merged one. A collection's title can be sensitive, so it is shown under the collection's own permission.
  Date: 2026-12-23.

- Decision: Administrators get no separate collection listing.
  Rationale: `collection.can_view` includes `policy->can_administer`, and each collection is linked to the policy when it is created, so `GET /v1/collections` already returns every collection to an administrator. Collections are far fewer than publications, so the lookup cost that led [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) to a catalog-only administrator listing does not apply yet.
  Date: 2026-12-23.

- Decision: EP-39 marks IR-6 completed, not EP-38.
  Rationale: IR-6's first two criteria are verified by the recipient opening and then being refused the original link while signed in as themselves, which needs real Shomei and En. Only EP-39's live journey has that, and EP-39 depends on EP-38, so EP-38 cannot wait for it. EP-38 sets the request to `in-progress` and records the in-process evidence.
  Date: 2026-12-23.

- Decision: Background passes run every 30 seconds for interrupted collection deletes (EP-36), membership changes and post-erasure unlink jobs (EP-37). Other collection intents wait for a retry or the next mutation, as publication role intents do.
  Rationale: An unfinished role grant harms nobody while it waits. An unfinished delete leaves a collection no one can open or list, with its title still stored and its publications still naming it. An unfinished membership change leaves En and the membership table disagreeing about who can open a page. Neither should depend on someone knowing to retry.
  Date: 2026-12-23.

- Decision: The standalone schema is the only schema changed. Kikan-En, the TypeScript client and the web console are not changed by this initiative, and the Labs rollout is documented and not carried out.
  Rationale: No Hanmoto deployment runs against Kikan-En, whose `hanmoto_publication` object is a separate model. The client and the console live in their own repositories with their own plans. The Labs En is a shared platform service whose tenant schema changes through a reviewed platform change by its operator, and under [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) the schema must be live before the server that writes collection tuples.
  Date: 2026-12-23.


- Decision: Admit only EP-38 M1 outside the En gate. Coordinate EP-34 through shared tests and keep the five work streams.
  Rationale: The existing publication role API is independently usable. The two schema edits must still work together.
  Date: 2026-12-25.

- Decision: Serialize inherited reads and deletion against membership changes and defer erasure unlinking until commit, as proposed in [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md).
  Rationale: En can acknowledge a move before PostgreSQL records it. Blocking conflicting work avoids exposing unrelated principals or recreating deleted activity. A failed erase leaves the live link intact.
  Date: 2026-12-25.


## Outcomes & Retrospective

Completed on 2026-12-25. A publisher can grant roles once and share existing and future publications through one collection. The API and CLI both support creation, roles, transfer, membership, listing and deletion. The live journeys verified team and individual access, agent publishing, revocation, direct grants surviving deletion and the boundary on publication ownership. Issued content grants retain their normal expiry.

Both gates passed, including the 1,000-publication En lookup and two consecutive runs with Shomei, En, PostgreSQL and Chromium. Omitting the Viewer grant failed at the first holder assertion. All 20 Cabal suites passed. Lost-response tests confirmed that the same publication ID and keys survive a retry, including when access changes. [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) records the authority, locking and recovery decisions. [ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) records the private worktree intent rule.

Two tests still tried to store legacy thumbnails. [FRIC-30](../friction-log/30-management-tests-still-write-the-legacy-thumbnail-size.md) and [FRIC-31](../friction-log/31-publish-recovery-test-still-stores-legacy-thumbnails.md) were resolved with the current WebP sample. No logged friction remains under the five plans.

Load the [En schema](../../config/publication.en) before the server and apply migrations through 0021. Use the management API for membership because En alone cannot enforce one collection per publication. The [consumer handoff](../plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md#consumer-handoff) lists the twelve operations and pin. Downstream changes and the Labs rollout remain outside this initiative.

Revision 2026-12-25 — Clarified the En gate and EP-34 integration, aligned authorization and recovery across EP-35 through EP-39, and added failure cases for the review findings.
