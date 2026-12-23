---
id: 37
slug: place-publications-in-collections-and-list-them-by-collection
title: "Place publications in collections and list them by collection"
kind: exec-plan
created_at: 2026-12-23T21:21:05Z
intention: "intention_01majca33yepssqj61be8tjj9c"
master_plan: "docs/masterplans/7-group-publications-into-collections-that-share-permissions.md"
provenance:
  created_by:
    model: "claude-fable-5-2"
    harness: "claude-code"
    at: 2026-12-23T21:21:05Z
---

# Place publications in collections and list them by collection

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A collection is a named group of publications with its own five roles. The two prerequisite plans make collections exist and make En, the authorization service, carry a collection role down to a linked publication. Nothing yet links a publication to a collection through Hanmoto. After this plan a manager of a publication can place it in a collection, move it to another and take it out, with `PUT` and `DELETE /v1/publications/{publication}/collection`. A person or an agent can also create a publication directly inside a collection by naming the collection in the creation request. From the moment a publication is in a collection, everyone who holds a role on the collection holds that role on the publication. When it leaves, their next request is denied.

The publication routes show the connection. Every publication summary names its collection, `GET /v1/publications?collection=col_…` lists only that collection's publications, and `GET /v1/publications/{publication}/collection/roles/{role}` tells a publication's manager who reaches the page through the collection. The publication's activity records each change of collection, and the collection's activity records each publication added or removed.

To see it working, run `just management-test`. Its new cases walk the scenario of the MasterPlan: an owner creates a collection, grants a second person Viewer on it and places a page in it. The second person, who holds no role on the page, lists it, opens it and is refused a retitle. The owner removes the page, and the second person's next request for it is denied.


## Progress

- [ ] Milestone 1, membership: `setPublicationCollection` and `clearPublicationCollection` place, move and remove a publication with one journaled En write, creation honors `collection`, erasing a publication and deleting a collection leave no link behind, and an interrupted change is finished by the recovery loop. `just management-test` passes with the membership cases.
- [ ] Milestone 2, seeing it: summaries name the collection and hide its title from callers who cannot view it, `?collection=` filters the listing, `listInheritedPublicationRoles` pages inherited holders, `docs/openapi.json` is regenerated, and `tests/api/collection-membership.hurl` validates.


## Surprises & Discoveries

(None yet.)


## Decision Log

- Decision: The target collection is checked in this order: `can_view`, then fresh `can_contribute`, then that its row is `active`. A caller who cannot view it, and any caller naming a deleted or unknown collection, gets 404 `collection_unavailable`. A caller who can view it but may not contribute gets 403 `permission_denied`. The publication side keeps today's behavior: 403 `permission_denied` without `can_manage`, 404 `publication_unavailable` only for a missing or erased publication after that check passed.
  Rationale: The MasterPlan defines `collection_unavailable` as "absent, deleted or not visible to the caller" and gives `permission_denied` to a caller who can see the collection. Existing publication handlers already answer 403 before they reveal whether a publication exists, and changing that here would make one resource behave two ways.
  Date: 2026-12-23.

- Decision: A membership change does not move the publication's `updatedAt`. It moves the `updated_at` of each collection involved.
  Rationale: `writeCatalog` in `hanmoto-core/src/Hanmoto/Publication/Catalog.hs` rewrites the catalog's `updated_at` from the event state on every event, so a value set by a membership change would be overwritten by the next event, and no event is written here. Role changes do not move it either. The collection's `updated_at` moves because the collection activity writer moves it with every entry it records.
  Date: 2026-12-23.

- Decision: One `administrative` flag describes a membership act. It is true when the caller lacks the direct form of `Manage` on the publication, or, when a target collection is named, lacks the direct form of `Contribute` on it. The publication's `collection_changed` entry and the collections' `publication_added` and `publication_removed` entries all carry that one value.
  Rationale: The act is one decision by one caller, and the journal's `RoleIntent` already stores one flag. Splitting it per resource would need a second stored flag and would let two audit entries for the same act disagree.
  Date: 2026-12-23.

- Decision: The role journal stores a `MembershipResult` for membership intents. `readRoleIntent` returns the stored result undecoded and each caller decodes it after comparing fingerprints. A request that changes nothing is journaled already finished, in one statement.
  Rationale: The journal's result is decoded as a `MutationResult` today, which cannot say which collection the publication ended in. Decoding before the fingerprint check would turn a reused key into a decoding fault where 409 `operation_key_conflict` is due. Writing a no-op finished means an unfinished row always carries a `JoinCollection` or `LeaveCollection`, so a membership intent can be told from a role intent by its relations alone.
  Date: 2026-12-23.

- Decision: An unfinished membership intent is finished only by `settleMembership`, which takes the shared fences of the collections the intent names before the role fence. Every handler that finishes pending role intents calls it before taking the role fence. A handler that still finds an unfinished membership intent inside the role fence answers 503 `database_unavailable`.
  Rationale: The MasterPlan fixes the lock order as collection fences, then the role fence. `changeRole` finishes a pending intent while holding only the role fence. Finishing a join there could re-write a link to a collection that `deleteCollection` is releasing under its exclusive fence. The 503 covers the rare case of an intent reserved between the settle and the fence, and a retry settles it.
  Date: 2026-12-23.

- Decision: When an unfinished intent would join a collection that is no longer `active`, the intent is withdrawn. En is put back to what the membership row says, the journal row is deleted and nothing is recorded.
  Rationale: The collection was deleted between the reservation and the recovery. Completing the join would link a publication to a deleted collection. Storing a made-up result would answer the retry with a success that did not happen. After a withdrawal the retry runs afresh and gets the honest 404 `collection_unavailable`.
  Date: 2026-12-23.

- Decision: The collection named at creation is part of the provisioning fingerprint. A retry of a creation with a different collection is refused, with 409 `publication_exists` before the publication exists and 409 `operation_key_conflict` after.
  Rationale: Neither the creation receipt nor `claimPublicationProvisioning` covers the collection today, so a retry naming another collection would be answered as a replay and the publication would sit in a collection the second request never named. The fingerprint for a creation without a collection stays byte-identical, so existing rows still match.
  Date: 2026-12-23.

- Decision: `AdminPublicationSummary` gains the same nullable `collection` field as `PublicationSummary`, filled from the catalog row with the title always present. The administrator listing gets no `collection` filter.
  Rationale: It is a separate type that does not embed `PublicationSummary`, so it would otherwise be the one summary that does not name its collection. The listing is already gated on `can_administer`, and the collection's `can_view` includes `policy->can_administer`, so no extra check is needed. An administrator filter is new scope the MasterPlan does not ask for.
  Date: 2026-12-23.


## Outcomes & Retrospective

(To be filled during and after implementation.)


## Context and Orientation

Hanmoto is a Haskell service that stores and serves publications, which are versioned sets of static files. Five Cabal packages matter here. `hanmoto-api` holds the HTTP contract as Servant route records and the OpenAPI document generated from them. `hanmoto-core` holds the event-sourced publication, its PostgreSQL store, the catalog and the activity log. `hanmoto-server` holds the request handlers and the adapter to En. `hanmoto-client` holds the `hanmoto` CLI. `hanmoto-migrations` holds the SQL migrations.

This plan is one of five under the MasterPlan `docs/masterplans/7-group-publications-into-collections-that-share-permissions.md`. Two of them must be complete before it starts. `docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md` is called EP-35 below, as the MasterPlan calls it, and `docs/plans/36-create-and-govern-collections-through-the-management-api.md` is called EP-36.

**En, tuples and arrows.** En (mori://shinzui/en) is the authorization service. It stores *tuples* of the form `object#relation@subject`, for example `publication:pub_1#viewer@person:ana`, and answers whether a subject holds a *permission* that the schema `config/publication.en` computes from relations. An *arrow*, written `relation->permission`, follows a relation to another object and asks the permission there. After EP-35, the tuple `publication:<id>#collection@collection:<id>`, called the *link tuple* below, makes six publication permissions include the collection's, for example `direct_view = owner | … | collection->direct_view`. Writing that tuple is what joining a collection means to En, and deleting it is leaving. En cannot limit a publication to one link tuple. Hanmoto does, with a primary key in PostgreSQL and by serializing changes.

**The Authority port.** Handlers never call En directly. They use the record `Authority` in `hanmoto-server/src/Hanmoto/Server/Authority.hs`, implemented for En by `hanmoto-server/src/Hanmoto/Server/En.hs` and by a fake in tests. The fields used here are `check`, `checkMany` (one batch request, one `Bool` per pair), `changeRelations publication key changes` (one atomic, idempotent En write) and `holdsDirectly`. A check is *fresh* when En is asked for this request even if a forwarded proof would cover it; `authorize environment True caller permission resource` in `hanmoto-server/src/Hanmoto/Server/Management.hs` does that. Permissions come in two forms ([ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md)): `can_x` includes deployment administrators through `policy->can_administer`, and `direct_x` does not. An act is recorded as `administrative` when the caller passes `can_x` but not `direct_x`, which `inheritedAuthority environment caller publication [permission]` computes.

**How handlers answer.** `hanmoto-server/src/Hanmoto/Server/Management.hs` holds every publication handler. Handlers run in `Operation a`, which is `ExceptT Failure IO a`. A *problem document* is the RFC 9457 `application/problem+json` body every management error uses, with a `code` from `problemCatalog` in `hanmoto-api/src/Hanmoto/Api/Result.hs` ([ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md)). A caller without the permission gets `PermissionDenied`, which is 403 `permission_denied`, even when the publication does not exist. `Hidden`, which is 404 `publication_unavailable`, is thrown by `publicationState` after authorization when the publication is missing or erased. `failed spec detail` builds any other problem. An *idempotency key* is the `Idempotency-Key` header, 1 to 256 characters, required on every mutating route. A repeat with the same key and request returns the first answer, and the same key with a different request gets 409 `operation_key_conflict`. A *Relay page* is the list envelope with `first`, `after`, `last` and `before` arguments, `edges` and `pageInfo`, a default of 20 and a maximum of 100. Page routes answer only 200, 400, 401, 403, 404, 500 and 503.

**The role fence and the role journal.** Role changes on one publication are serialized by the *role fence*, a PostgreSQL session advisory lock keyed `hanmoto:roles:<publication>`, taken on its own connection with a five-second timeout. `withRoleFence` in `Management.hs` wraps `withRoleFence` in `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs` and answers 503 `database_unavailable` on a timeout. The fence is not re-entrant, so code that holds it must not call code that takes it. The *role journal* is the table `hanmoto.publication_role_intents` ([ADR 005](../adr/005-gate-management-on-publication-authority.md)). Before a handler writes to En it reserves a row holding a `RoleIntent`: the actor, the operation key, a fingerprint of the request, the list of `RelationChange` values, an optional new owner and the administrative flag. It then writes to En and *finishes* the row by storing the result. A unique partial index allows one unfinished row per publication. `changeRole` in `Management.hs` is the pattern: take the fence, authorize, finish any pending intent with `applyRole`, replay by actor and key, plan, reserve, apply. `finishRoleIntent` stores a `MutationResult` and records a `role_changed` activity row when the intent has relations and no owner. `readRoleIntent` decodes the stored result as a `MutationResult`.

**Creation and erasure.** `createPublication` in `Management.hs` runs under the role fence. It authorizes `Create`, looks for a receipt with `Store.lookupPublicationReceipt`, claims the identity with `Store.claimPublicationProvisioning` (an upsert that never changes an existing row and returns whether the stored fingerprint equals the requested one), writes the ownership tuples and `LinkPolicy` in one `changeRelations` call, and commits the creation event with `Store.submitPublicationWith … (const (PolicyLinks.markLinked publication))`. That last argument is the `onCommit` hook, a `Tx.Transaction` run inside the commit and skipped on a receipt replay. The `erase` handler authorizes `Erase` under the role fence and calls `Storage.erasePublicationAudited` from `hanmoto-core/storage/Hanmoto/Publication/Storage/Publish.hs`. It removes no En tuples today. Inside the erasure commit, `writePrivateData` in `hanmoto-core/src/Hanmoto/Publication/Store.hs` deletes the publication's descriptive rows, its activity and its role intents.

**The catalog and summaries.** Listings intersect the identifiers En's lookup returns with `hanmoto.publication_catalog` and page by the keyset `(updated_at DESC, publication_id ASC)` ([ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)). `hanmoto-core/src/Hanmoto/Publication/Catalog.hs` holds `CatalogFilter` (four fields, built positionally in `listPublications` and in `hanmoto-server/src/Hanmoto/Administration/Handler.hs`), `CatalogRow`, the shared `FROM` clause `catalogBase` and `listCatalog`. `publicationSummary :: Management -> Catalog.CatalogRow -> PublicationSummary` in `Management.hs` is pure and exported. `listPublications` and `publicationDetail` use it, and so does the administrator listing, which builds the separate type `AdminPublicationSummary` from `hanmoto-api/src/Hanmoto/Administration/Api.hs`. Role holders are read from En one role at a time with En's own cursors ([ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md)); the handler `listRoles` in `Management.hs` is the model.

**Activity.** `hanmoto-core/src/Hanmoto/Publication/Activity.hs` writes `hanmoto.publication_activity` with `recordActivity`. A row's `source_key` is unique within its publication and the insert ignores a conflict, so a retried write records once ([ADR 013](../adr/013-project-erasable-publication-activity-with-source-facts.md)). The column `kind` is limited by the CHECK constraint `publication_activity_kind`, which a migration replaces whenever a kind is added. On 2026-12-23 the latest such migration is `hanmoto-migrations/migrations/application/0017-publication-analytics.sql`. `ActivityKind` is the Haskell enumeration, and the OpenAPI enum is generated from it. The wire shape `ActivityEntry` in `hanmoto-api/src/Hanmoto/Api/Publication/Activity.hs` is flat with one optional field per kind-specific value, and `activityEntry` in `Management.hs` fills those fields from the row's `details`. `backfillRelatedActivity` rebuilds `role_changed` rows from finished role intents.

**What must exist before starting.** EP-35 and EP-36 must be Complete in the MasterPlan's registry. From EP-35 this plan uses `CollectionId` (`KindID "col"`) in `hanmoto-core/src/Hanmoto/Publication/Identity.hs`, and in `Authority.hs` the permission `Contribute`, the resource `ExistingCollection`, the relation changes `JoinCollection` and `LeaveCollection` accepted by `changeRelations`, and the fields `holdsDirectlyOn` and `readCollectionRoles`. It also uses the fake authority in `hanmoto-server/test/ManagementTest.hs`, extended there to understand collection roles and link tuples. From EP-36 it uses the tables `hanmoto.collections` and `hanmoto.collection_members`, the problem codes `collection_id`, `collection_unavailable` and `collection_conflict`, the collection fence in shared mode, the `deleteCollection` handler, the collection client for tests, and four transaction-level functions: read a publication's collection, put a membership row, delete a membership row, and record a collection activity row. The MasterPlan leaves the module and function names of those to that plan, which names them as follows. In `hanmoto-core/src/Hanmoto/Collection/Store.hs`: `readMembership`, `putMembership`, `deleteMembership` and `releaseMembers`, all `Tx.Transaction` values, and the readers `readCollection` and `collectionState`, which run in the `Store` effect. In `hanmoto-core/src/Hanmoto/Collection/Activity.hs`: `recordCollectionActivity`, with the kinds `CollectionPublicationAdded` and `CollectionPublicationRemoved`. In `hanmoto-server/src/Hanmoto/Server/CollectionJournal.hs`: `withCollectionFence` with `SharedFence`, `pendingCollectionIntent` and `finishCollectionIntent`. Where this plan says "the function EP-36 exposes for …", it means these; confirm them against that plan's Interfaces and Dependencies section and the code. That plan gives no transaction-level read of a collection's status and title, and lets this plan add readers to `Hanmoto.Collection.Store`, so add one here where a transaction needs it. Two properties are needed and must be checked first. The four membership functions must be `Tx.Transaction` values in `hanmoto-core`, because `Store.hs` in that package calls them and `hanmoto-core` cannot import `hanmoto-server`. The shared fence must nest, so that two collections can be held at once. If either is missing, fix it in that plan's code, record the change in both Decision Logs, and continue. The first block of Concrete Steps confirms the rest.

**Relevant ADRs.** Besides those linked above: [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) keeps descriptive data out of events and removable, which is why membership is a table row and not an event. [ADR 015](../adr/015-associate-publications-with-canonical-mori-projects.md) is the precedent for a one-to-one link where the first link needs less authority than a move. [ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md) keeps role changes out of the public `hanmoto.v1` facts, and membership produces none. EP-35 writes the ADR for the collection relation as the next free number in `docs/adr/` (022 on 2026-12-23). This plan amends that record in the same change with the lock order, the settle and withdrawal rules, the `updatedAt` rule and the erasure cleanup. No cross-repository ADR applies.

**Out of scope.** The CLI flags and commands belong to `docs/plans/38-manage-collections-and-roles-from-the-hanmoto-cli.md`. The user documents and the run against real Shomei and En belong to `docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md`. This plan changes `hanmoto-client/app/Main.hs` only where a changed type or client function would otherwise not compile. The built-in console under `hanmoto-server/viewer/` is not changed.


## Plan of Work

### Milestone 1: membership

At the end of this milestone a publication can be placed in a collection, moved and removed through the API, created inside one, and cleaned out of one by erasure or by the collection's deletion. Run `just management-test`. It is accepted when the membership cases listed under Validation and Acceptance pass.

**The contract.** In `hanmoto-api/src/Hanmoto/Api/Publication.hs` define and export `CollectionRef`, `CollectionMembership` and `MembershipResult` as shown in Interfaces and Dependencies. Derive their JSON instances the way `PublicationSummary` does, without `omitAbsent`, so a missing title or collection is sent as `null`. Add the routes `placeInCollection` and `leaveCollection` to `PublicationRoutes` beside `associate` and `dissociate`, which are their templates. Add `collection :: !(Maybe Text)` as the third field of `PublicationDraft`. An absent field decodes as `Nothing`, so existing clients are unaffected. Add `Nothing` at every construction: `hanmoto-client/app/Main.hs` (in `publishBundle`), and the tests `ManagementTest.hs`, `EventsFeedTest.hs`, `MoriFeedTest.hs`, `AssociationTest.hs` and `PublicationEventsTest.hs` under `hanmoto-server/test/`. Add the two operation ids `setPublicationCollection` and `clearPublicationCollection` to `operationIds` in `hanmoto-api/src/Hanmoto/Api/OpenApi.hs` and the path `/v1/publications/{publication}/collection` to `servedPaths` in `hanmoto-api/test/OpenApiTest.hs` now, and regenerate `docs/openapi.json`, so the OpenAPI suite passes at the end of this milestone.

**The activity kind.** Add `CollectionChanged`, with the text `collection_changed`, as the last constructor of `ActivityKind` and to `kindText` and `parseKind`. Write a new migration under `hanmoto-migrations/migrations/application/`, numbered after the last file there (0021 if EP-36 took 0020), named `…-collection-membership-activity.sql`, and append its name to `manifest`. It drops and re-adds `publication_activity_kind` exactly as `0017-publication-analytics.sql` does, with `'collection_changed'` added to the list in the newest migration that mentions the constraint. A `collection_changed` row's `details` are `{"collection": "col_…", "previous": "col_…"}`, each value null when there is none. Add the optional fields `collection` and `previousCollection`, both bare identifiers, to `ActivityEntry`, and read them from `details` in `activityEntry` with the keys `collection` and `previous`.

**The journal.** In `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs` make the changes listed in Interfaces and Dependencies. `readRoleIntent` returns the result as a `Data.Aeson.Value`. `finishRoleIntent` accepts any `ToJSON` result, returns whether it finished the row, and does not record `role_changed` when `membershipChange intent` is `Just`. `finishMembershipIntent` calls it and, only when it finished the row, does the rest in the same transaction: delete the membership row when the intent leaves a collection, put it when the intent joins one (with `added_by` the actor), record the publication's `collection_changed` entry with source key `collection:<actor>:<operation>`, and record `publication_removed` in the collection left and `publication_added` in the collection joined, each with source key `member:<publication>:<actor>:<operation>` and details `{"publication": "pub_…"}`. `recordSettledIntent` inserts a row with its result already set, ignoring a conflict on the primary key. `withdrawRoleIntent` deletes an unfinished row. `pendingIntentPublications` lists the publications that have an unfinished row. Update `changeRole` and `applyRole` in `Management.hs` for the new types: `changeRole` decodes the `Value` as a `MutationResult` after the fingerprint comparison. In `backfillRelatedActivity`, add a condition that skips an intent whose `relations` array has an element tagged `JoinCollection` or `LeaveCollection`. `RelationChange` uses aeson's generic encoding, in which a constructor is the `tag` key; confirm that against the instance EP-35 left before writing the SQL.

**Placing and removing.** Add `placePublication` and `removeFromCollection` to `Management.hs` beside `associatePublication`, and wire them into `publicationServer` with the existing `write` helper, using `Auth.Manage` and `Auth.ExistingPublication`. `write` parses the publication, makes the fresh `can_manage` check and parses the idempotency key. `placePublication` then proceeds as follows.

It parses the body's `collection` with `parseIdentifier` and the `ProblemSpec` EP-36 added for `collection_id`. It calls `settleMembership`. It reads the publication's current collection without a lock, takes the shared fence of that collection and of the target in ascending identifier order (one fence when they are equal or there is no current collection), and then takes the role fence. Inside, it repeats the fresh `Manage` check, as `changeRole` does. It reads the pending intent: a role intent is finished with `applyRole`, and a membership intent gets 503 `database_unavailable`. It looks up `(actor, key)` with `readRoleIntent`: a finished row with the same fingerprint returns its stored `MembershipResult`, a different fingerprint gets 409 `operation_key_conflict`. The fingerprint is `digestIntent publication author key ("collection" :: Text, Just target)`. It calls `publicationState`, so an erased publication is 404 and an archived one is allowed, as for role changes. It reads the current collection again, and if it differs from the first read it answers 409 `collection_conflict`. It checks the target in the order the Decision Log gives: `checkMany` of `(View, ExistingCollection target)` and 404 `collection_unavailable` when false, `authorize environment True caller Auth.Contribute (Auth.ExistingCollection target)`, then the collection's row, and 404 `collection_unavailable` unless it is `active`. A collection whose delete was interrupted keeps an `active` row until the delete finishes, so it then calls EP-36's `pendingCollectionIntent` for the target and answers 409 `collection_conflict` when the unfinished intent is a delete. Only the target is checked this way; leaving a collection that is being deleted is allowed. It computes the administrative flag from `inheritedAuthority` and `holdsDirectlyOn principal Contribute (ExistingCollection target)`.

If the publication is already in the target, it calls `recordSettledIntent` with `MembershipResult publication (Just target) False` and returns that. Otherwise it reserves a `RoleIntent` whose relations are `[LeaveCollection current | there is one] <> [JoinCollection target]` and whose owner is `Nothing`, and calls `applyMembership`. A move is therefore one intent and one En write holding both changes.

`applyMembership` is the shared second half. It calls `changeRelations publication intent.fingerprint intent.relations`, takes the time, and runs `finishMembershipIntent` in one transaction with `MembershipResult publication joined True`. `removeFromCollection` follows the same path with the fingerprint request `("collection" :: Text, Nothing :: Maybe Text)`, the shared fence of the current collection only, no target checks, and the relations `[LeaveCollection current]`. When the publication is in no collection it journals `MembershipResult publication Nothing False` with `recordSettledIntent`.

**Settling.** `settleMembership environment publication` reads the pending intent without a lock and returns when there is none or it is a role intent. For a membership intent it takes the shared fences of the collections the intent names, ascending, then the role fence, and reads the pending intent again. If the same intent is still pending and every collection it joins is `active` with no unfinished delete, it calls `applyMembership`. If a collection it joins is not `active`, or has an unfinished delete, it withdraws: it writes `[LeaveCollection joined] <> [JoinCollection c | the membership row names c]` to En, calls `withdrawRoleIntent`, and returns. Call `settleMembership` as the first step of `changeRole`, before its `withRoleFence`, and make `changeRole` answer 503 `database_unavailable` when the pending intent it finds inside the fence is a membership intent.

**Creating inside a collection.** In `createPublication`, parse `draft.collection` first. When it is present, take the collection's shared fence around the existing `withRoleFence`, and after the `Create` check make the target checks above, including the one for an unfinished delete. Pass the collection to `claimPublicationProvisioning`, which gains a `Maybe CollectionId` argument folded into its fingerprint only when present. On the receipt-replay branch call the same function too, and answer 409 `operation_key_conflict` when it returns `False`; for a matching retry it is a pure comparison, because the upsert never changes a stored row. Add `JoinCollection collection` to the one `changeRelations` call, between the ownership tuples and `LinkPolicy`. Extend the `onCommit` hook: after `PolicyLinks.markLinked`, put the membership row and record the publication's `collection_changed` entry (`previous` null) and the collection's `publication_added` entry, with the source keys above built from the creation's key. The flag is `not` the result of `holdsDirectlyOn principal Contribute (ExistingCollection collection)`. In the `retitle` handler, answer 400 with `Problems.badRequest` when `draft.collection` is present.

**Erasing a publication.** In the `erase` handler, inside its role fence and after the checks, collect the collection in the membership row and any collection named by a pending membership intent, and when the list is not empty call `changeRelations` with a `LeaveCollection` for each, before `Storage.erasePublicationAudited`. The handler takes no collection fence. In `writePrivateData`, in the `ErasePublication` branch, delete the membership row with the function EP-36 exposes, and when a row was deleted record `publication_removed` in that collection's activity with source key `member:<publication>:erased`, the actor and time of the `PublicationErased` event, and the commit's administrative flag. `writePrivateData` gains that flag as an argument; its one call site, in `submitPublicationAudited`, has it in scope.

**Deleting a collection.** EP-36's `deleteCollection` removes every membership row of the collection in the one transaction that finishes its delete intent, the delete branch of `finishCollectionIntent` in `hanmoto-server/src/Hanmoto/Server/CollectionJournal.hs`, using the publication identifiers its `releaseMembers` returns. Extend that branch so the same transaction also records, for each of those publications, a `collection_changed` entry in that publication's activity, with `collection` null, `previous` the deleted collection, the deleting actor and that request's administrative flag, and the source key `collection:released:<collection>`.

**Recovery.** Add `recoverMembershipIntents :: Management -> IO ()` to `Management.hs`: it reads `pendingIntentPublications`, runs `settleMembership` for each, and reports a failure on standard error without stopping, as `reconcilePolicyLinks` in `hanmoto-server/src/Hanmoto/Server/PolicyLinks.hs` does. In `hanmoto-server/app/Standalone.hs` define `recoverMemberships` beside `recoverAnalytics` as a loop that calls it every 30 seconds, and add one `withAsync recoverMemberships` to the chain that starts `reconcile`, `mirrorTeams`, `pruneFacts` and `recoverAnalytics`.

**Tests.** Add the membership cases to `hanmoto-server/test/ManagementTest.hs`, beside the collection cases EP-36 added and using its way of creating a collection. Name them as the transcript in Concrete Steps shows. The fake's `failProvision` flag applies an En write and then reports an outage, which is how the interrupted cases are driven.

### Milestone 2: seeing it

At the end of this milestone the publication routes show membership. Run `just management-test`, `cabal test hanmoto-api:hanmoto-api-openapi`, `just openapi-check` and `just api-validate`. It is accepted when the listing cases pass and the generated document is committed.

**The catalog.** In `hanmoto-core/src/Hanmoto/Publication/Catalog.hs` add `collection :: !(Maybe CollectionId)` as the last field of `CatalogFilter`, and `collection :: !(Maybe CollectionId)` and `collectionTitle :: !(Maybe Text)` as the last fields of `CatalogRow`. Extend `catalogBase` with `LEFT JOIN hanmoto.collection_members cm USING (publication_id) LEFT JOIN hanmoto.collections col ON col.collection_id = cm.collection_id`, select `cm.collection_id` and `col.title`, extend `catalogDecoder`, and add the filter condition `cm.collection_id = …` to `listCatalog`. The join cannot multiply rows, because `publication_id` is the primary key of `collection_members`. Pass `Nothing` in the administrator handler's `CatalogFilter`.

**Summaries and titles.** Add `collection :: !(Maybe CollectionRef)` as the last field of `PublicationSummary`. Change `publicationSummary` to take the set of collections the caller may view: it builds `CollectionRef identifier title` with the title only when the identifier is in the set. Add a helper in `Management.hs` that takes the rows about to be returned, collects their distinct collections, and makes one `checkMany` of `(View, ExistingCollection c)` for them, skipping the call when there are none. `listPublications` reads the page of rows, calls the helper once, and then maps the rows. `publicationDetail` does the same for its one row. In `hanmoto-server/src/Hanmoto/Administration/Handler.hs`, pass the empty set where `summary` calls `publicationSummary`, and fill the new `collection` field of `AdminPublicationSummary` straight from the row, title included.

**The filter.** Add an optional lenient `collection` query parameter of type `Text` after `q` on `ManagementRoutes.list`, and a matching argument to `listPublications`. Parse it with `parseFilter` and a `CollectionId` parser, answer a malformed value with `invalidFilter "collection" …`, and put the identifier in the `CatalogFilter`. No extra En check is made: the listing is still the caller's visible set, only narrowed, so a caller learns nothing about a collection they cannot view beyond publications they can already see. The generated client function gains an argument. Pass `Nothing` in `hanmoto-client/app/Main.hs` and in `ManagementTest.hs`, `PaginationTest.hs` and `MoriFeedTest.hs` under `hanmoto-server/test/`.

**Inherited role holders.** Add the route `inheritedRoles` to `PublicationRoutes` with the same shape as the `listRoles` route under the path `collection/roles/{role}`. Its handler uses `pageRead Auth.Manage`, rejects an unknown role as `listRoles` does, reads the publication's collection, answers 404 `collection_unavailable` when there is none, and maps `readCollectionRoles collection relation page` with `roleAssignment`. The caller needs no role on the collection.

**OpenAPI.** Add `listInheritedPublicationRoles` to `operationIds`, the path `/v1/publications/{publication}/collection/roles/{role}` to `servedPaths`, and the operation to `pageOperations`. In `OpenApiTest.hs` add `Nothing` to the positional `PublicationSummary`, and validate `CollectionRef` (once with a title, once without), `CollectionMembership`, `MembershipResult` (once with a null collection), a `PublicationSummary` carrying a collection, and a `PublicationDraft` naming one. Regenerate with `just openapi`.

**Tests and the Hurl fragment.** Add the listing cases to `ManagementTest.hs` as one case named `listings name and filter by collection`. Write `tests/api/collection-membership.hurl` and register it in `hurl-workbench.dhall` as fragment, workflow and `Mutating` recipe named `collection-membership`, with the parameters `base_url`, `person_token`, `publication_id` and `collection_id` (add the `collection_id` parameter to the workspace if EP-36 did not add it for `tests/api/collections.hurl`). The fragment creates a collection and a publication, places the publication, repeats the request and compares bodies, reads the detail, lists with `?collection=`, pages the inherited owners, sends a malformed filter, removes the publication, repeats the removal under a new key, and erases what it created.


## Concrete Steps

Work from the repository root inside the development shell (`nix develop`). The in-process suites need neither En nor Shomei. Leave `HANMOTO_TEST_EN_URL` unset, or `ManagementTest` runs its real-En check and skips the cases added here.

Confirm the prerequisites before editing anything.

```bash
grep -n "^| 3[56] " docs/masterplans/7-group-publications-into-collections-that-share-permissions.md
grep -n "CollectionId" hanmoto-core/src/Hanmoto/Publication/Identity.hs
grep -n "Contribute\|ExistingCollection\|JoinCollection\|LeaveCollection\|holdsDirectlyOn\|readCollectionRoles" hanmoto-server/src/Hanmoto/Server/Authority.hs
grep -n "collection_id\|collection_unavailable\|collection_conflict" hanmoto-api/src/Hanmoto/Api/Result.hs
grep -ln "collection_members" hanmoto-migrations/migrations/application/*.sql
grep -ln "publication_activity_kind" hanmoto-migrations/migrations/application/*.sql
```

The first command must show both rows ending in `Complete`. Every other command must print at least one line. The last lists the migrations that define the kind constraint; the highest number holds the list to copy.

```text
| 35 | Inherit publication roles from an En collection relation | … | None | None | Complete |
| 36 | Create and govern collections through the management API | … | EP-35 | None | Complete |
```

After the edits of Milestone 1:

```bash
just build
just management-test
just association-test
just mori-feed-test
just events-feed-test
just openapi
cabal test hanmoto-api:hanmoto-api-openapi
just format
```

`just build` compiles every test suite as well, because `cabal.project` sets `tests: True`, so a missed `PublicationDraft` construction fails there. The management suite must end like this, with the membership cases among its lines:

```text
  a publication joins, moves between and leaves a collection: OK
  a publication is created inside a collection:               OK
  erasure and collection deletion release membership:         OK
Test suite hanmoto-server-management: PASS
```

After the edits of Milestone 2:

```bash
just build
just management-test
cabal test hanmoto-server:hanmoto-server-pagination
just openapi
just openapi-check
cabal test hanmoto-api:hanmoto-api-openapi
just api-validate
just format
git status --short
```

The management suite now also prints `listings name and filter by collection: OK`. `just openapi-check` prints nothing and exits 0 when `docs/openapi.json` matches the code. `just api-validate` exits 0. `git status --short` must show `docs/openapi.json`, the new migration and `manifest`, the new Hurl fragment and `hurl-workbench.dhall` among the changes, and nothing under `docs/user/`.

The recipe can also be run against a disposable standalone stack with real Shomei and En, as `tests/api/README.md` describes for the `publications` recipe. That run is not required here; the plan named under Out of scope owns it.

```bash
hurl-workbench --workspace hurl-workbench.dhall test recipe collection-membership \
  --allow-mutating --variable base_url=http://127.0.0.1:8080 \
  --variable publication_id=<fresh-pub-id> --variable collection_id=<fresh-col-id>
```


## Validation and Acceptance

The cases below are written against the fake authority's tokens in `ManagementTest.hs`: `owner` and `member` are people, `administrator` is the deployment administrator, and `agent` is an agent whose accountable owner is `owner`. Each is a required assertion in the suite.

Milestone 1 is accepted when all of these hold.

- The scenario. `owner` creates collection A, grants `member` Viewer on it, creates publication P and sends `PUT …/collection` with `{"collection": A}`. The answer is `{"publication": P, "collection": A, "changed": true}`. Repeating the request with the same key returns the identical body, and the same key with another collection is 409 `operation_key_conflict`. `member` reads P's detail with the capabilities `["view"]`, and `member`'s retitle of P is 403 `permission_denied`. `owner` sends `DELETE …/collection` and gets `"collection": null, "changed": true`. `member`'s next detail request is 403 `permission_denied`. A second `DELETE` under a new key returns `"changed": false`.
- A move. P is placed in A and then in B. The fake holds exactly one link tuple for P, naming B. P's activity has one new `collection_changed` entry with `collection` B and `previousCollection` A. A's activity gained `publication_removed` and B's gained `publication_added`.
- Refusals. `agent`, an editor of P with Editor on A, is refused with 403 `permission_denied`. A manager of P with no role on A gets 404 `collection_unavailable`. A manager of P with only Viewer on A gets 403 `permission_denied`. A deleted collection and an unknown identifier get 404 `collection_unavailable`, and a malformed one gets 400 `collection_id`. A retitle whose body names a collection is 400 `bad_request`.
- A collection manager. `member`, holding Manager on A and no role on P, removes P from A. The `collection_changed` entry has `administrative` false. The same removal by `administrator` has `administrative` true.
- Creation. `agent`, holding Editor on A, creates a publication with `"collection": A`. `member`, a Viewer of A, reads it at once. Its activity shows `created` and `collection_changed`. Repeating the creation with the same key and collection B is 409 `operation_key_conflict`.
- Interruption. With `failProvision` set, a placement answers 503 `authorization_unavailable`. After the flag is cleared and `recoverMembershipIntents` is called once, repeating the request with the same key returns `"changed": true`, and P's activity holds exactly one `collection_changed` entry. A second interrupted placement is left unfinished, and a role grant on P made after the flag is cleared succeeds and finishes it first: the fake holds the link tuple, and the placement's retry returns `"changed": true`.
- Cleanup. Erasing P while it is in A removes its link tuple from the fake and adds `publication_removed` to A's activity, and A's `publicationCount` drops by one. Deleting collection B adds a `collection_changed` entry with `previousCollection` B to each publication it held.

Milestone 2 is accepted when all of these hold.

- `owner`'s listing and detail of P show `"collection": {"collection": A, "title": "…"}`. A person holding Viewer on P directly and no role on A sees `"collection": {"collection": A, "title": null}`. A publication in no collection shows `"collection": null`.
- `GET /v1/publications?collection=A` returns exactly the caller's visible publications that are in A, an unknown collection returns an empty page, and a malformed value returns the Relay 400 naming the parameter `collection`.
- `GET …/collection/roles/viewer` as `owner` returns `member`. As `member`, a viewer, it is 403. For a publication in no collection it is 404 `collection_unavailable`.
- The administrator listing shows the collection with its title for every publication.
- `cabal test hanmoto-api:hanmoto-api-openapi` passes, `just openapi-check` is silent, and `docs/openapi.json` contains the three operation ids and the schemas `CollectionRef`, `CollectionMembership` and `MembershipResult`.

The early check between this plan and its consumers is the OpenAPI suite, which validates each new shape against the generated schema, and the membership cases, which exercise EP-35's port functions through the fake EP-35 extended. The run against a real En belongs to the plan named under Out of scope.


## Idempotence and Recovery

Every step can be repeated. The migration replaces a CHECK constraint with a superset and is applied once by the migration runner. An older server never writes the new kind, so rolling the server back needs no change to the database. Apply the migration before starting the new server. `just openapi` and `just format` are deterministic.

The runtime paths are built to be retried under the same idempotency key.

- A placement, move or removal interrupted after its intent was reserved leaves an unfinished row. `settleMembership` finishes it, from the retry, from the next role change on that publication, or from the recovery loop within about 30 seconds. The En write is idempotent, and the membership row and the three activity rows are written in the transaction that finishes the row, exactly once.
- If the collection being joined was deleted in the meantime, the intent is withdrawn and the retry gets 404 `collection_unavailable`. The publication stays where its membership row says.
- A creation interrupted after its En write is completed by the retry with the same key, as today. If the collection was deleted meanwhile, the retry gets 404 `collection_unavailable` and the publication is not created.
- An erasure removes the link tuple and then commits. If the commit fails, the membership row still names the collection while En no longer links it. That is the safe direction: the collection's role holders lose access early. Retrying the erasure completes it. A caller who decides not to erase restores the link by removing the publication from the collection and placing it again.

A link tuple written straight into En by an operator is not seen by Hanmoto and is not repaired by it; the MasterPlan records that limit.


## Interfaces and Dependencies

No new library is needed. The shapes and routes in `hanmoto-api/src/Hanmoto/Api/Publication.hs` follow the MasterPlan's wire contract:

```haskell
data CollectionRef = CollectionRef {collection :: !Text, title :: !(Maybe Text)}
data CollectionMembership = CollectionMembership {collection :: !Text}
data MembershipResult = MembershipResult {publication :: !Text, collection :: !(Maybe Text), changed :: !Bool}

data PublicationDraft = PublicationDraft {title :: !Text, description :: !(Maybe Text), collection :: !(Maybe Text)}
-- PublicationSummary gains a last field:  collection :: !(Maybe CollectionRef)

-- in PublicationRoutes; operation ids setPublicationCollection, clearPublicationCollection, listInheritedPublicationRoles
placeInCollection :: mode :- "collection" :> Retriable (ReqBody '[JSON] CollectionMembership :> Reply 'PUT "Publication placed in a collection" MembershipResult),
leaveCollection :: mode :- "collection" :> Retriable (Reply 'DELETE "Publication removed from its collection" MembershipResult),
inheritedRoles :: mode :- "collection" :> "roles" :> Capture' '[Lenient] "role" RoleName :> Credentials (RelayPage 20 100 :> Paged 'GET "Holders of a role inherited from the collection" RoleAssignment),
```

`ActivityEntry` in `hanmoto-api/src/Hanmoto/Api/Publication/Activity.hs` gains `collection :: !(Maybe Text)` and `previousCollection :: !(Maybe Text)`. `AdminPublicationSummary` in `hanmoto-api/src/Hanmoto/Administration/Api.hs` gains `collection :: !(Maybe CollectionRef)`. `ManagementRoutes.list` gains the query parameter `collection`.

In `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs` (the first two change, the rest are new):

```haskell
readRoleIntent :: (Store :> es) => PublicationId -> Text -> Text -> Eff es (Maybe (RoleIntent, Maybe Value))
finishRoleIntent :: (ToJSON result) => PublicationId -> RoleIntent -> UTCTime -> result -> Tx.Transaction Bool
finishMembershipIntent :: PublicationId -> RoleIntent -> UTCTime -> MembershipResult -> Tx.Transaction ()
recordSettledIntent :: (ToJSON result) => PublicationId -> RoleIntent -> result -> Tx.Transaction ()
withdrawRoleIntent :: PublicationId -> RoleIntent -> Tx.Transaction ()
pendingIntentPublications :: (Store :> es) => Eff es [PublicationId]
-- Just (left, joined) when the relations hold a JoinCollection or LeaveCollection.
membershipChange :: RoleIntent -> Maybe (Maybe CollectionId, Maybe CollectionId)
```

In `hanmoto-server/src/Hanmoto/Server/Management.hs` (new, except the changed `publicationSummary`):

```haskell
placePublication :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> CollectionMembership -> Operation MembershipResult
removeFromCollection :: Management -> Auth.VerifiedCaller -> PublicationId -> Domain.OperationKey -> Operation MembershipResult
applyMembership :: Management -> PublicationId -> Roles.RoleIntent -> Operation MembershipResult
settleMembership :: Management -> PublicationId -> Operation ()
recoverMembershipIntents :: Management -> IO ()
publicationSummary :: Management -> Set CollectionId -> Catalog.CatalogRow -> PublicationSummary
```

In `hanmoto-core`:

```haskell
-- Hanmoto.Publication.Activity: ActivityKind gains CollectionChanged ("collection_changed") as its last constructor.
-- Hanmoto.Publication.Catalog: CatalogFilter gains collection :: !(Maybe CollectionId);
--   CatalogRow gains collection :: !(Maybe CollectionId) and collectionTitle :: !(Maybe Text).
-- Hanmoto.Publication.Store:
claimPublicationProvisioning :: (Store :> es) => PublicationId -> CommandActor -> OperationKey -> Text -> PublicationMetadata -> Maybe CollectionId -> Eff es Bool
```

Consumed from `docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md`, which must be Complete: `CollectionId`; `Auth.Contribute`; `Auth.ExistingCollection`; `Auth.JoinCollection` and `Auth.LeaveCollection` through `changeRelations`; `holdsDirectlyOn`; `readCollectionRoles`; the fake authority's collection behavior. The stored JSON of `RelationChange` must keep a constructor tag the backfill filter can match.

Consumed from `docs/plans/36-create-and-govern-collections-through-the-management-api.md`, which must be Complete: the tables `hanmoto.collections` and `hanmoto.collection_members`; the `ProblemSpec` values for `collection_id`, `collection_unavailable` and `collection_conflict`; the shared-mode collection fence, nestable and answering 503 `database_unavailable` on a timeout; in `hanmoto-core`, as `Tx.Transaction` values, the functions that read a publication's collection, put and delete a membership row, read a collection's status and title, and record a collection activity row; the release step of `deleteCollection`, which this plan extends; the `details` shape `{"publication": "pub_…"}` for `publication_added` and `publication_removed`; and the client and test helpers that create a collection and grant a role on it.

Produced for `docs/plans/38-manage-collections-and-roles-from-the-hanmoto-cli.md`: the client functions `placeInCollection`, `leaveCollection` and `inheritedRoles` on the publication client, the `collection` argument of the listing client, and the `collection` field of `PublicationDraft`. Produced for `docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md`: the regenerated `docs/openapi.json` and the recipe `collection-membership`.
