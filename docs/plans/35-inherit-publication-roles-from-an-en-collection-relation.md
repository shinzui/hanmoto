---
id: 35
slug: inherit-publication-roles-from-an-en-collection-relation
title: "Inherit publication roles from an En collection relation"
kind: exec-plan
created_at: 2026-12-23T21:21:05Z
intention: "intention_01majca33yepssqj61be8tjj9c"
master_plan: "docs/masterplans/7-group-publications-into-collections-that-share-permissions.md"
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
      note: "Supply the strict fake Authority fields in M2. Distinguish schema checks from relationship filters in the previous-schema probe and use the required filter and dryRun envelope for rollback."
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:39:23Z
      mode: "update"
      note: "Keep authority construction complete in M2 and correct the schema probe, gate and rollback requests."
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:48:32Z
      mode: "implement"
      note: "Exercise the collection permission matrix and scale gate on disposable En and PostgreSQL."
---

# Inherit publication roles from an En collection relation

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Today a person can open or change a Hanmoto publication only if a role was granted to them, or to their team, on that one publication, or if they administer the whole deployment. Nothing lets one grant cover a group of publications.

After this plan the authorization layer understands a *collection*: an object that carries the same five roles a publication has and that publications can be linked to. Whoever holds a role on a collection holds that role on every publication linked to it, in addition to roles granted on the publication itself. A collection Viewer can open every linked publication, an Editor can also publish to them, and a Manager can also manage and share them. Ownership is not shared: nobody gains the right to erase a publication or transfer it through a collection.

This plan delivers the rule and the code that asks about it. It does not deliver any way for a user to create a collection. That is the work of [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md) and [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md), which need this plan complete first.

You can see it working in two ways. Against a disposable En, the authorization service, the adapter test seeds a collection with a Viewer and links a publication to it. The Viewer, who holds nothing on the publication, is then allowed to view it, finds it in their list of visible publications, and loses both when the link is removed. In the in-process API test, a person given the Viewer role on a collection reads `GET /v1/publications/{publication}` for a linked publication they were refused a moment earlier, and an archive by a collection Manager is recorded in the publication's activity with `administrative: false` while the same act by a deployment administrator is recorded with `administrative: true`.

The first milestone is a gate for collection work in [docs/masterplans/7-group-publications-into-collections-that-share-permissions.md](../masterplans/7-group-publications-into-collections-that-share-permissions.md). If a real En does not behave as the design assumes, stop collection work. The publication-only commands in [EP-38 M1](38-manage-collections-and-roles-from-the-hanmoto-cli.md) can proceed.


## Progress

- [x] M1 passed on 2026-12-25 with the live matrix, management and association suites. The edited `config/publication.en` passes `en-server check-schema`, and `just management-test` in its real-En mode proves the collection decision matrix on a linked publication through `check`, `batch-check` and `lookup`, that an administrator holds no direct authority through a collection, and that a lookup across a 1,000-publication collection is exhausted inside En's default 3000 ms deadline. The En commit and the measured times are recorded in Surprises & Discoveries.
- [x] M2 passed on 2026-12-25 with both live schemas and the in-process JSON compatibility checks. Against the same En, every new port function passes its adapter test: collection role writes, joining, leaving and an atomic move, collection lookup, collection role pages, releasing members a page at a time, and clearing a collection. Against an En that still has the previous schema, schema-dependent decisions and writes fail closed, relationship filters return empty results, and publication calls keep working.
- [x] M3 passed on 2026-12-25. `just management-test` in its in-process mode shows a collection Viewer reading and listing a linked publication, a collection Manager's archive recorded as not administrative, an administrator's restore recorded as administrative, and a collection Owner refused erasure. The ADR for the collection relation exists and ADR 010 points at it.


## Surprises & Discoveries

On 2026-12-25, mori://shinzui/en at `7ba0a8ef750ac697f145270dfd4a5bef41916fbb` accepted the schema. One exhausted page of 1,000 took 14 ms. Ten adapter pages took 128 ms in total. Keep the existing page size of 100. The previous schema for M2 is in Hanmoto commit `b671895`. On that schema the checks and writes failed closed. Filtering relationships still succeeded with no matches. On the current schema En allowed the read-write credential to clear the collection and rejected an agent owner.


## Decision Log

- Decision: The gate has two time limits. One raw `lookup` page of 1,000 collected publications must report `exhausted` in under 3000 ms, and the adapter's own paged `lookup` must return all 1,000 in under 3000 ms in total. Missing the first stops the initiative. Missing only the second leads to one named remedy before any escalation: raise the adapter's lookup page size from 100 to En's cap of 1,000 and measure again.
  Rationale: The MasterPlan asks that the lookup finish within En's default deadline. En recomputes the whole reverse walk for every page, and the adapter asks for 100 objects a page, so 1,000 results take ten full pages when the last is exhausted. Every listing request pays that total before its first page ([ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)), so the total is the number that matters to a user. The page size is this plan's to change and can reduce ten walks to one.
  Date: 2026-12-23.

- Decision: `clearCollection` uses En's `POST /v1/relationships/delete-by-filter` with the filter `{objectType: collection, objectId}` and `dryRun: false`. `releaseCollectionMembers` does not; it queries one page of links by subject and deletes exactly those tuples.
  Rationale: Clearing has nothing to report, and one filtered delete is atomic and repeatable. Releasing must return which publications were released so the caller can update PostgreSQL and each publication's activity, and delete-by-filter returns only a count. If En refuses the filtered delete to Hanmoto's key, fall back to querying pages by object and deleting them, and record that here.
  Date: 2026-12-23.

- Decision: `changeCollectionRelations` answers `Left AuthorityUnavailable` without calling En when its list contains `JoinCollection` or `LeaveCollection`. `holdsDirectlyOn` answers `Right True` without calling En for a resource that has no `direct_*` permissions (`NewPublication`, `DeploymentPolicy`, `Project`).
  Rationale: A membership change is a relationship on the publication, and the MasterPlan gives it to `changeRelations` alone. A caller that mixes the two has a bug, and failing closed before any write keeps the bug from half-applying. Authority on the policy and on projects is never inherited, so asking En whether it is direct can only produce an error.
  Date: 2026-12-23.

- Decision: The proof that a server deployed before the schema fails closed is a separate mode of the adapter test, selected with `HANMOTO_TEST_EN_PREVIOUS_SCHEMA=1`, run against a second disposable En that loads the schema as it was before this plan.
  Rationale: One En process serves one schema, and an En holding collection tuples refuses to reload a schema without the `collection` type. The check is cheap, and [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) makes "schema before server" an operator rule that should be backed by an observed failure mode.
  Date: 2026-12-23.

- Decision: After validation, ADR 022 is announced by one closing line in ADR 010. `docs/initial-spec.md` is not edited.
  Rationale: The corpus announces an amending record this way; [ADR 005](../adr/005-gate-management-on-publication-authority.md) ends with a line pointing at ADR 010. The initial specification links to no ADR anywhere and is kept as the historical statement of intent. The new ADR's Context cites its §7.1 and §12 instead.
  Date: 2026-12-23.


## Outcomes & Retrospective

The current and previous schema tests, the in-process management test and the association suite passed. The live service and the fixture agree on inherited access and local ownership. ADR 022 records the authorization decision. [FRIC-30](../friction-log/30-management-tests-still-write-the-legacy-thumbnail-size.md) was resolved by using the current thumbnail sample.


## Context and Orientation

Hanmoto is a Haskell service that stores immutable revisions of HTML publications. Its packages are `hanmoto-api` (HTTP route types), `hanmoto-core` (domain and PostgreSQL store), `hanmoto-server` (handlers, providers and executables), `hanmoto-client` (the `hanmoto` CLI), `hanmoto-workers` and `hanmoto-migrations`. This plan works in `hanmoto-server` and `hanmoto-core`, one schema file and one ADR.

**En, tuples and the schema.** En (mori://shinzui/en, checked out at `/Users/shinzui/Keikaku/bokuno/en`; confirm with `mori registry show shinzui/en --full`) is the authorization service. It stores *tuples*, each meaning "this subject has this relation on this object" and written `object#relation@subject`, for example `publication:pub_123#viewer@person:user_abc`. A text *schema* declares, for each object type, its *relations* (which tuples may be stored and which subject types they accept) and its *permissions* (expressions over relations that En computes and never stores). Hanmoto's schema is `config/publication.en`. A subject can be one object (`person:user_abc`) or a *userset*, which means everyone holding a relation on another object: `team:readers#member` is every member of the team `readers`. An *arrow*, written `relation->permission` inside a permission, means "follow this relation to the objects it points at and ask that permission there". The schema already uses one: every publication has a `policy` tuple pointing at the single object `publication_policy:hanmoto`, and `can_view = direct_view | policy->can_administer` lets deployment administrators view every publication.

**En's HTTP calls.** Hanmoto uses the first five of these today, and the sixth is new to it in this plan. `POST /v1/check` answers whether one subject holds one permission on one object. `POST /v1/batch-check` answers a list of such questions in one request and reports a question it cannot evaluate as denied. `POST /v1/lookup` lists the objects of one type on which a subject holds a permission, in pages, each with a state: `exhausted`, `hasMore`, or `truncated` when a time budget ran out. `POST /v1/relationships` writes a list of `tuples` and removes a list of `deletes` in one atomic transaction; writing a tuple that exists and deleting one that does not are both harmless. `POST /v1/relationships/query` pages stored tuples matching a filter on object type, object ID, relation, subject type and subject ID. `POST /v1/relationships/delete-by-filter` deletes every tuple matching such a filter and requires an explicit `dryRun` field. Hanmoto sends `"consistency": {"mode": "fullyConsistent"}` on every read, so it never depends on En's consistency tokens.

**The publication schema today.** In `config/publication.en` the `publication` object has the relations `owner`, `manager`, `editor`, `commenter`, `viewer`, `guest` and `policy`. For each kind of authority it has a `direct_<name>` permission computed from roles alone and a `can_<name>` permission that adds the administrator arrow, for example `direct_manage = owner | manager` and `can_manage = direct_manage | policy->can_administer`. `can_publish = owner | manager | editor` has no administrator term. `direct_erase = owner` decides who may erase or transfer a publication. The schema language has no comments, and each declaration must fit on one line.

**Direct and administrative authority.** Hanmoto records every change in a publication's activity feed, with a flag `administrative`. The flag is true when the caller was allowed by the `can_` permission but does not hold the `direct_` one. `inheritedAuthority` in `hanmoto-server/src/Hanmoto/Server/Management.hs` computes it by calling the port function `holdsDirectly`. This is why the collection terms in this plan go inside the publication's `direct_*` permissions, and why they point at the collection's `direct_*` permissions: a collection Manager is using an ordinary role, and an administrator must not look like a role holder on every collected publication.

**The Authority port and its adapter.** A *port* here is a record of functions that the handlers call without knowing who answers. `hanmoto-server/src/Hanmoto/Server/Authority.hs` defines the record `Authority` with the fields `authenticate`, `verifyProof`, `check`, `checkMany`, `lookup`, `resolveSubject`, `changeRelations`, `holdsDirectly`, `readAdministrators`, `readRoles`, `linkPolicies`, `checkShare` and `changeShare`. It also defines `Permission` (`Create | Administer | View | ViewHistory | Publish | Manage | Own | Erase | ShareInternal | ShareExternal | PublishInto | Index | ReadEvents`), `Resource` (`NewPublication | ExistingPublication | DeploymentPolicy | Project`), `Subject` (`PersonSubject | AgentSubject | TeamMembers`), `Relation` (`Owner | Manager | Editor | Commenter | Viewer`), `RelationChange` (`PutRelation Subject Relation | RemoveRelation Subject Relation | LinkPolicy`) and `unavailableAuthority`, a record whose every field answers `Left AuthorityUnavailable`. The *adapter* `hanmoto-server/src/Hanmoto/Server/En.hs` implements the port against En's HTTP API in `bindEn`, a record update. Its helpers matter here: `permissionName` maps a `Permission` to an En name (`View` to `can_view`, `Own` to `direct_erase`), `directPermission` maps it to the `direct_*` name where one exists, `resourceRef` maps a `Resource` to an En object, `tuple` and `policyTuple` build tuples whose object is always a publication, and the local `pages` loop and `lookupResponse` page `/v1/lookup` 100 objects at a time with the object type `publication` written into both. `pages` follows `hasMore` and `truncated` cursors and answers `AuthorityUnavailable` when a cursor repeats. Every En request goes through `hanmoto-server/src/Hanmoto/Server/ProviderHttp.hs`, whose `postProvider` treats any status other than 200 as `AuthorityUnavailable`. The management API reports errors as *problem documents*, JSON bodies of media type `application/problem+json` with a stable `code`. The handlers turn `AuthorityUnavailable` into the 503 problem `authorization_unavailable`, and `Denied` into the 403 problem `permission_denied`. Lists use the Relay shape from the `relay-pagination` library: a `PageRequest` (size, direction, cursor) asks for a `Connection` of edges with cursors, and the library's `checkConformance` walks a listing at a given page size and verifies that the pages agree with the full list.

**How relation changes are stored.** `hanmoto-server/src/Hanmoto/Server/RoleJournal.hs` writes each role change to the table `hanmoto.publication_role_intents` before calling En, as JSON derived generically from `RoleIntent`, which holds a list of `RelationChange`. With aeson's default options the existing constructors are stored as `{"tag":"PutRelation","contents":[{"tag":"PersonSubject","contents":"user_…"},"Viewer"]}`, the same with `RemoveRelation`, and `{"tag":"LinkPolicy"}`. Adding constructors leaves those encodings unchanged. Identifiers are `KindID` values from the `mmzk-typeid` library, which encode to JSON as their text form, such as `pub_01h…`.

**The tests.** `hanmoto-server/test/ManagementTest.hs` is the suite `hanmoto-server:hanmoto-server-management`, run by `just management-test`. With no environment it starts the API in-process against a temporary PostgreSQL and a *fake authority*: an explicit `Auth.Authority` record over an `IORef (Map PublicationId [(Subject, Relation)])`, with the helpers `hasRole` (roles alone), `isAdmin` and `effectiveRole` (roles or administrator), and bearer tokens `agent`, `orphan`, `unreachable`, `member`, `administrator` and `owner`. When `HANMOTO_TEST_EN_URL` and `HANMOTO_TEST_EN_KEY` are set it runs `exerciseEn` from `hanmoto-server/test/EnAcceptance.hs` instead, which seeds tuples straight into a real En and asserts what the adapter returns. That mode needs a fresh En database on every run, because it asserts exact lookup results for fixed subject names. `hanmoto-server/test/AssociationFixture.hs` holds a second, smaller fake authority shared by four other suites; it must keep compiling.

**ADRs.** [ADR 005](../adr/005-gate-management-on-publication-authority.md) makes En the only place a permission is decided and requires relationship changes to be journaled, retried under a stable key and serialized per publication. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) introduced the `policy` arrow, the `direct_*` permissions as the separate basis for the audit, the exclusion of publishing from administrator authority, and the rule that the schema reaches En before the server that needs it. [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md) makes every listing ask En `lookup` for the caller's whole visible set first, which is why lookup cost is part of this plan's gate. [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md) reads role holders from En with one query per role and En's own cursors, which `readCollectionRoles` follows. [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) proposes the parent relation left open in `docs/initial-spec.md` §7.1 and §12. This plan verifies it. No cross-repository ADR applies. En's behavior is cited below from files inside mori://shinzui/en by project-relative path, because those files have no artifact-level Mori URI yet.

**En facts this plan relies on**, read in En's source at commit `7ba0a8ef750ac697f145270dfd4a5bef41916fbb` (2026-12-22). An arrow may target a permission, and that permission may contain another arrow (`en-core/src/En/Schema/Parse.hs`, `en-core/src/En/Check.hs`). "Lookup agrees with check", including through arrows and nested usersets (`docs/user/queries-and-writes.md`, section Lookup). A lookup without `deadlineMillis` gets 3000 ms, and one page returns at most 1,000 objects (`docs/user/service-and-operations.md`). Adding an object type or a relation strands no stored tuple; editing a permission changes decisions without stranding anything; any edit rotates the schema hash; `en-server check-schema FILE` exits 0, 1 or 2 for safe, stranding and unreadable; `SIGHUP` reloads `EN_SCHEMA_PATH` (same file). A write naming a type or relation the active schema lacks is refused whole with `400 schema_violation`, and a check or lookup naming one is refused with `400 unknown_relation` (`docs/user/queries-and-writes.md`, `en-servant/src/En/Servant/Seam.hs`). A relationship filter must name an object type or a subject type (`en-core/src/En/Effect/TupleStore.hs`). En has no release tags, so the commit actually tested must be recorded.

**Outside this plan.** No route, table, migration, CLI command or OpenAPI change belongs here. No handler calls the new write functions yet. Kikan-En (mori://shinzui/kikan-en) keeps its own, different `hanmoto_publication` schema and is not touched.


## Plan of Work

### Milestone 1: the schema, the read side and the gate

This milestone changes the schema, teaches the port to ask about collections, and proves against a real En that the answers are the ones the design needs. At its end the edited schema is checked in, the adapter can check a collection and tell direct from inherited authority on one, and the real-En mode of `just management-test` passes with new collection assertions. It writes no collection tuple through the port; the test seeds them with raw En requests, as `EnAcceptance.hs` already does for its fixtures.

Preserve the policy, `Enroll` permission, adapter and fixture changes from [EP-34](34-manage-deployment-membership-with-the-hanmoto-cli.md) if present. Run both sets of En assertions on the merged schema. Save the pre-collection schema from that same baseline for M2.

Edit `config/publication.en`. Add this object type between `publication` and `share_link`. The file already refers to `share_link` before declaring it, so declaration order does not matter to En.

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

Inside `object publication`, add the line `relation collection: collection` after `relation policy: publication_policy`, and replace six permission lines with these. Leave every other line, including `permission direct_erase = owner` and all `can_*` lines except `can_publish`, exactly as it is.

```text
  permission direct_manage = owner | manager | collection->direct_manage
  permission can_publish = owner | manager | editor | collection->can_publish
  permission direct_view_history = owner | manager | editor | collection->direct_view_history
  permission direct_view = owner | manager | editor | commenter | viewer | collection->direct_view
  permission direct_share_internal = owner | manager | collection->direct_share_internal
  permission direct_share_external = owner | manager | collection->direct_share_external
```

On a collection, `can_view` reads it, `can_contribute` puts a publication into it, `can_manage` renames it and changes its roles, and `can_erase` deletes it and transfers it. `direct_view_history` and the two `direct_share_*` permissions exist only so the publication's arrows have something to point at. No arrow points at a collection `can_*` permission other than `can_publish`, which has no administrator term.

In `hanmoto-core/src/Hanmoto/Publication/Identity.hs`, add and export `type CollectionId = KindID "col"` beside `PublicationId`. A collection identifier therefore reads `col_` followed by 26 characters.

In `hanmoto-server/src/Hanmoto/Server/Authority.hs`, add the constructor `Contribute` to `Permission`, the constructor `ExistingCollection !CollectionId` to `Resource`, and the field `holdsDirectlyOn :: !(Principal -> Permission -> Resource -> IO (Either AuthorityFailure Bool))` to `Authority`, with an `unavailable` entry in `unavailableAuthority`. Extend the comment above `Permission`: `Contribute` applies only to a collection, and on a collection only `View`, `Contribute`, `Manage`, `Erase` and `Own` mean anything.

In `hanmoto-server/src/Hanmoto/Server/En.hs`, map `Contribute` to `can_contribute` in `permissionName` and to `Just "can_publish"` in `directPermission`, and map `ExistingCollection collection` to `objectRef "collection" (KindID.toText collection)` in `resourceRef`. The other permission names are the same on both object types, so `check` and `checkMany` need no other change. Implement `holdsDirectlyOn` in `bindEn`: for `ExistingPublication` and `ExistingCollection`, answer `True` when `directPermission` has no entry and otherwise check the direct name on `resourceRef resource`; for any other resource answer `True` without a request. Make the existing `holdsDirectly` field call it with `ExistingPublication`, so `inheritedAuthority` in `Management.hs` keeps working unchanged.

Keep every suite compiling with the smallest honest answers: in the fake authority of `hanmoto-server/test/ManagementTest.hs`, give `hasRole` the case `Auth.Contribute -> []`, answer `Denied` and `False` for `Auth.ExistingCollection` in `check` and `checkMany`, and set `holdsDirectlyOn` to delegate to `hasRole` for a publication and answer `False` for a collection. In `hanmoto-server/test/AssociationFixture.hs`, add `Auth.ExistingCollection _ -> pure False` to `decide`. Milestone 3 replaces the first of these with real behavior.

Extend `hanmoto-server/test/EnAcceptance.hs` with a new function, called at the end of `exerciseEn`, that uses subject names of its own so nothing it seeds collides with the existing fixtures. Generate a collection `shelf` and a publication `page`. Seed with one raw `POST /v1/relationships`: on `collection:<shelf>`, `owner@person:shelf-owner`, `manager@person:shelf-manager`, `editor@person:shelf-editor`, `commenter@person:shelf-commenter`, `viewer@person:shelf-viewer`, `viewer@team:shelvers#member` and `policy@publication_policy:hanmoto`; `team:shelvers#member@person:shelf-team-member`; and on `publication:<page>`, `owner@person:page-owner`, `policy@publication_policy:hanmoto` and `collection@collection:<shelf>`. The subject of that last tuple is `{"kind": "id", "objectType": "collection", "objectId": "<shelf>"}`. The existing seed already makes `person:administrator` a deployment administrator.

Assert this matrix on `Auth.ExistingPublication page` with `authority.check`, expecting `Right ()` for yes and `Left Auth.Denied` for no.

| Subject | View | ViewHistory | Publish | Manage | ShareInternal | ShareExternal | Erase | Own |
|---|---|---|---|---|---|---|---|---|
| `shelf-viewer`, `shelf-commenter`, `shelf-team-member` | yes | no | no | no | no | no | no | no |
| `shelf-editor` | yes | yes | yes | no | no | no | no | no |
| `shelf-manager`, `shelf-owner` | yes | yes | yes | yes | yes | yes | no | no |
| `administrator` | yes | yes | no | yes | yes | yes | yes | no |
| `page-owner` | yes | yes | yes | yes | yes | yes | yes | yes |

Assert on `Auth.ExistingCollection shelf` that `shelf-viewer` has only `View`; `shelf-editor` has `View` and `Contribute`; `shelf-manager` adds `Manage` and lacks `Erase`; `shelf-owner` has all four and `Own`; `administrator` has `View`, `Contribute`, `Manage` and `Erase` and lacks `Own`; and `page-owner` has none. Assert the direct forms with the port: `holdsDirectly (user shelf-manager) Manage page` is `Right True`; `holdsDirectly (user administrator) Manage page` is `Right False`; `holdsDirectlyOn (user shelf-owner) Erase (ExistingPublication page)` is `Right False`; and `holdsDirectlyOn (user administrator)` is `Right False` for `Manage` and for `Contribute` on `ExistingCollection shelf`. Assert one `checkMany` for `shelf-editor` that mixes object types, `[(View, page), (Manage, page), (Contribute, shelf), (Manage, shelf)]`, and expect `Right [True, False, True, False]`. Assert `lookup`: `View` for `shelf-viewer` and for `shelf-team-member`, `Publish` for `shelf-editor`, and `Manage` for `shelf-manager` each return exactly the set holding `page`, and `Own` for `shelf-owner` returns the empty set. Then delete the `collection` tuple with a raw request whose body is `{"tuples": [], "deletes": [<that tuple>]}`, assert that `shelf-viewer` is denied `View` on `page` and that their `lookup` is empty, and write the tuple back.

Finish with the scale measurement. Generate a collection `bulk` and 1,000 publication identifiers. Seed `collection:<bulk>#viewer@person:bulk-reader` and, in requests of 200 tuples, one `collection@collection:<bulk>` tuple per publication and nothing else. First send one raw `POST /v1/lookup` for `person:bulk-reader`, permission `can_view`, `objectType` `publication`, `limit` 1000, a null `cursor`, full consistency, the required `"context": {"values": {}}` and no `deadlineMillis`. Assert HTTP 200, exactly 1,000 objects, `state.status` equal to `exhausted`, and a wall-clock time under 3000 ms. Then time `authority.lookup (user bulk-reader) Auth.View`, assert it returns exactly the 1,000 identifiers, and assert the total is under 3000 ms. Print both times on standard error in the form shown in Concrete Steps so they can be copied into this plan.

This is the gate. If any matrix cell, the mixed batch, or a lookup result is wrong, or the single raw page is not exhausted within 3000 ms, stop. Record the En commit, the failing assertion and En's response in Surprises & Discoveries, and take the finding to the owner of [docs/masterplans/7-group-publications-into-collections-that-share-permissions.md](../masterplans/7-group-publications-into-collections-that-share-permissions.md) before any further collection work. EP-38 M1 is independent. The choices at that point are an improvement request against mori://shinzui/en or a different inheritance design, and neither is this plan's to make alone. If only the adapter's paged total exceeds 3000 ms, change the `limit` in the `pages` loop from 100 to 1000, measure again, and record both numbers and the change in the Decision Log; escalate only if it still fails.

### Milestone 2: the write side of the port

This milestone lets Hanmoto change collection relationships and enumerate collections through the port. At its end the adapter can write a collection's roles and policy link, join a publication to a collection, remove it and move it atomically, list the collections a subject can reach, page a collection's role holders, release a collection's members a page at a time and clear a collection. The real-En mode proves each, and a second mode proves the failure a too-early server deployment would produce.

In `Authority.hs`, add `JoinCollection !CollectionId` and `LeaveCollection !CollectionId` to `RelationChange`, keeping the derived JSON instances, and add five fields to `Authority`, each with an `unavailable` entry in `unavailableAuthority`.

```haskell
lookupCollections :: !(Principal -> Permission -> IO (Either AuthorityFailure (Set CollectionId))),
changeCollectionRelations :: !(CollectionId -> Text -> [RelationChange] -> IO (Either AuthorityFailure ())),
readCollectionRoles :: !(CollectionId -> Relation -> PageRequest -> IO (Either AuthorityFailure (Either RelayPageError (Connection Subject)))),
releaseCollectionMembers :: !(CollectionId -> IO (Either AuthorityFailure [PublicationId])),
clearCollection :: !(CollectionId -> IO (Either AuthorityFailure ()))
```

Populate all five strict fields in the explicit `Auth.Authority` constructor in `hanmoto-server/test/ManagementTest.hs` in M2. Delegate each to its matching field on `Auth.unavailableAuthority` until M3 implements it. Build and run the in-process management suite at this boundary.

The two new constructors are stored as `{"tag":"JoinCollection","contents":"col_…"}` and the same with `LeaveCollection`. Rows already in `hanmoto.publication_role_intents` decode as before because their encodings do not change. Pin that with pure assertions at the top of the in-process test in `ManagementTest.hs`: decode the three literal JSON values quoted in Context and Orientation and expect the three existing constructors, and round-trip the two new ones. If a quoted literal does not decode before the constructors are added, the quotation is wrong and not the code: take the literal from `Data.Aeson.encode` on the unmodified type, pin that, and correct this plan. Adding the constructors makes three pattern matches incomplete; complete them. `roleChange` inside `hanmoto-server/src/Hanmoto/Server/Management.hs`, which turns stored changes into the activity feed's role entries, answers `Nothing` for both. `applyChanges` in `ManagementTest.hs` and `update` in `AssociationFixture.hs` leave their role sets unchanged for both.

In `En.hs`, extend `changeRelations` so `JoinCollection collection` adds, and `LeaveCollection collection` deletes, the tuple whose object is the publication, whose relation is `collection`, and whose subject is the concrete object `collection:<id>`. Both lists still travel in the one `writeTuples` request, so a call holding a `LeaveCollection` and a `JoinCollection` is an atomic move. Implement `changeCollectionRelations` with a collection-object version of `tuple` and `policyTuple`: `PutRelation` and `RemoveRelation` write and delete role tuples on `collection:<id>`, and `LinkPolicy` writes `collection:<id>#policy@publication_policy:hanmoto`. A list containing `JoinCollection` or `LeaveCollection` answers `Left AuthorityUnavailable` and sends nothing. The second argument is the caller's mutation key, unused by this adapter as it is in `changeRelations`.

Make the `pages` loop and `lookupResponse` take the En object type and an identifier parser, keep `lookup` calling them with `publication` and the `pub` prefix, and implement `lookupCollections` with `collection` and the `col` prefix. An identifier En returns that does not parse fails the whole lookup, as it does today for publications. Implement `readCollectionRoles` as `relationshipPage manager endpoint "collection" (KindID.toText collection) (relationName relation) (readSubject "member")`.

Implement `releaseCollectionMembers` with `queryProvider` on `/v1/relationships/query?first=100` and the filter `{"objectType": "publication", "relation": "collection", "subjectType": "collection", "subjectId": "<id>"}` under full consistency. Read each returned tuple's object identifier, delete exactly those tuples with one `writeTuples [] deletes`, and return the identifiers that parse as publications. Build each delete from the identifier text as En returned it, so a link written by hand on an object that is not a valid publication identifier is removed too. An empty page returns `Right []`. If a page held tuples but none parsed, read the next page before returning, so an empty list always means no link remains. Implement `clearCollection` as one `POST /v1/relationships/delete-by-filter` with the body `{"filter": {"objectType": "collection", "objectId": "<id>"}, "dryRun": false}`; any 200 reply with a `count` is success.

Add a second function to `EnAcceptance.hs`, called after the Milestone 1 function and reusing its `shelf`, `page` and `bulk`. It asserts the following, each mutation twice where a repeat is meaningful. `changeCollectionRelations` on a new collection `second` with `[PutRelation second-owner Owner, PutRelation operator Editor, PutRelation (TeamMembers "shelvers") Viewer, LinkPolicy]` answers `Right ()` twice, after which `second-owner` may `Erase` it, the agent `operator` may `Contribute`, `shelf-team-member` may `View`, and `administrator` may `Manage`. A `RemoveRelation` takes a role away. `[PutRelation operator Owner]` answers `Left AuthorityUnavailable` and changes nothing, because the schema does not accept an agent as owner; note this for the plan that writes handlers. `[JoinCollection shelf]` passed to `changeCollectionRelations` answers `Left AuthorityUnavailable`. `changeRelations page "move" [LeaveCollection shelf, JoinCollection second]` answers `Right ()`, after which `shelf-viewer` is denied `View` on `page`, `shelf-team-member` is still allowed through `second`, and a raw relationship query for `publication:<page>` with relation `collection` returns exactly one tuple. `LeaveCollection` of a collection the publication is not in answers `Right ()`. `lookupCollections` returns `shelf` for `shelf-viewer` with `View`; `second` for `second-owner` with `Own`; and for `administrator` with `View` a set containing `shelf`, `second` and not `bulk`, which has no policy link. `readCollectionRoles shelf Viewer` returns `shelf-viewer` and `TeamMembers "shelvers"`, and passes `checkConformance` the way the existing `readRoles` assertion does. `releaseCollectionMembers bulk` returns 100 distinct identifiers on each of ten calls and `[]` on the eleventh, after which `lookup (user bulk-reader) View` is empty. `clearCollection shelf` answers `Right ()` twice, after which `shelf-owner` is denied `View` on the collection and `readCollectionRoles shelf Owner` is empty.

Add a third function, `exercisePreviousSchema`, exported from `EnAcceptance.hs` and chosen in `main` of `ManagementTest.hs` when `HANMOTO_TEST_EN_PREVIOUS_SCHEMA` is `1` beside the URL and key, and run under the test name `collections fail closed on the previous schema`. It runs against an En that loaded the schema from before this plan and asserts that Hanmoto fails closed. For a fresh publication `p` and collection `c`: `check` of `View` on `ExistingCollection c` is `Left AuthorityUnavailable`; `changeCollectionRelations c` with an owner and `LinkPolicy` is `Left AuthorityUnavailable`; `changeRelations p` with `[PutRelation owner Owner, LinkPolicy, JoinCollection c]` is `Left AuthorityUnavailable`, and `check` of `View` on `p` for that owner is then `Left Denied`, which shows En refused the whole batch; `lookupCollections` is `Left AuthorityUnavailable`; the same `changeRelations` without the `JoinCollection` is `Right ()` and the owner may then `View`; and `checkMany` of `View` on `p` and on `c` is `Right [True, False]`, because En reports the pair it cannot evaluate as denied. On the same empty pre-collection database, also assert an empty role page, `Right []` from `releaseCollectionMembers` and a successful zero-match `clearCollection`. These operations filter stored relationships without evaluating the new permissions. EP-36 checks row existence before authorizing a detail read, so that read returns 404 after a failed create. Creation and listing return 503.

### Milestone 3: the in-process authority and the decision record

This milestone makes the fake authority answer as the schema does, proves the inheritance through routes that exist today, and validates the proposed ADR. At its end the in-process mode of `just management-test` passes with a collection scenario, and the decision is recorded.

In `ManagementTest.hs`, add two references beside `roles`: `collectionRoles`, an `IORef (Map CollectionId [(Auth.Subject, Auth.Relation)])`, and `memberships`, an `IORef (Map PublicationId CollectionId)`. Change `hasRole` so a principal holds a permission on a publication through its own roles or, for every permission except `Erase` and `Own`, through the same role set on the collection `memberships` names. Add `collectionRole`, the direct decision on a collection: every role for `View`; owner, manager and editor for `Contribute`; owner and manager for `Manage`; owner for `Erase` and `Own`. Its effective form adds `isAdmin` for `View`, `Contribute`, `Manage` and `Erase`. Wire the port: `check` and `checkMany` use the effective form for `ExistingCollection`; `holdsDirectlyOn` uses `hasRole` for a publication, `collectionRole` for a collection and `True` otherwise, and `holdsDirectly` calls it; `changeRelations` also applies `JoinCollection` and `LeaveCollection` to `memberships`, where a leave removes the entry only if it names that collection; `changeCollectionRelations` applies `PutRelation` and `RemoveRelation` to `collectionRoles`, creates the entry if absent, and honors the existing `failProvision` switch as `changeRelations` does; `lookupCollections` filters the keys of `collectionRoles` by the effective form, so an administrator sees every collection as En's policy arrow makes them; `readCollectionRoles` pages with the existing `rolePage`; `releaseCollectionMembers` removes and returns up to 100 publications whose entry names the collection; and `clearCollection` deletes the collection's entry. The existing publication `lookup` stays as it is.

Add a block to the in-process test, before the `exerciseCli` call, using a fresh publication and collection so nothing above it changes. As `owner`, create a publication `shelved`. Confirm `member` is refused its detail with `permission_denied`. Write `member` as `Viewer` into `collectionRoles` for a new collection and write the membership, both directly into the references. `member` now reads the detail with capabilities `["view"]`, finds `shelved` in `serviceClient.management.list` with a page of 100, and is refused `retitle` with `permission_denied`. Change the role to `Manager`. `member` archives `shelved`, then `administrator` restores it, and the owner's activity page filtered to `archived` and `restored` reads `administrative` as `[True, False]`, newest first. Change the role to `Owner`. `member`'s detail lists `manage` and not `erase`, and `member`'s erase is refused with `permission_denied`. Remove the membership, and `member` is refused the detail again.

Review [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) against the observed decisions. After M1 through M3 pass, mark the authorization decision accepted with the date, record the En commit and measured lookup times, and link it from the end of ADR 010. Distinguish the proposed recovery work in EP-36 and EP-37 from the evidence collected here. If the gate fails, leave the record proposed.


## Concrete Steps

Work from the repository root `/Users/shinzui/Keikaku/bokuno/hanmoto` inside `nix develop`, which supplies `cabal`, `initdb`, `pg_ctl` and `createdb`. Build En once from its own checkout and record the commit in Surprises & Discoveries.

```bash
cd /Users/shinzui/Keikaku/bokuno/en
git rev-parse HEAD
cabal build en-server en-migrate
export EN_SERVER="$(cabal list-bin en-server)" EN_MIGRATE="$(cabal list-bin en-migrate)"
cd /Users/shinzui/Keikaku/bokuno/hanmoto
```

Create a scratch PostgreSQL the way `tests/acceptance/standalone_stack.py` does, with two empty En databases, and migrate both. Use a new scratch directory for every run of the real-En mode; its assertions expect an En that holds nothing else.

```bash
export EN_SCRATCH="$(mktemp -d)"
initdb -D "$EN_SCRATCH/pg" -U hanmoto_test -A trust --no-locale -E UTF8
pg_ctl -D "$EN_SCRATCH/pg" -l "$EN_SCRATCH/postgres.log" -o "-c listen_addresses='' -k '$EN_SCRATCH'" -w start
for name in en en_previous; do
  createdb -h "$EN_SCRATCH" -U hanmoto_test "$name"
  DATABASE_URL="host=$EN_SCRATCH user=hanmoto_test dbname=$name" "$EN_MIGRATE" up
done
export EN_DB="host=$EN_SCRATCH user=hanmoto_test dbname=en"
```

Check the edited schema before any server loads it. Exit status 0 means the file parses, validates and strands no stored tuple; 2 means the file itself is wrong and names the line.

```bash
EN_DATABASE_URL="$EN_DB" "$EN_SERVER" check-schema config/publication.en; echo "exit $?"
```

```text
exit 0
```

Start a disposable En on the edited schema, keeping its process ID so it can be stopped by ID and by nothing else.

```bash
export EN_KEY="$(openssl rand -hex 24)"
EN_DATABASE_URL="$EN_DB" EN_PORT=18181 EN_SCHEMA_PATH="$PWD/config/publication.en" \
  EN_API_KEYS_READ_WRITE="hanmoto:$EN_KEY" "$EN_SERVER" > "$EN_SCRATCH/en.log" 2>&1 &
echo $! > "$EN_SCRATCH/en.pid"
```

Run the real-En mode. It is the gate in Milestone 1 and grows in Milestone 2.

```bash
HANMOTO_TEST_EN_URL=http://127.0.0.1:18181 HANMOTO_TEST_EN_KEY="$EN_KEY" just management-test
```

```text
collection lookup, one page of 1000: 212 ms, exhausted
collection lookup, adapter pages of 100: 1840 ms
standalone authority against En: OK
All 1 tests passed
```

The times are examples. Record the observed times. For M2 use the schema saved before editing, preserving unrelated changes including EP-34. The example assumes the current HEAD still has that baseline. If the edit was committed already, substitute the recorded baseline commit and include any subsequently integrated policy changes. Verify the fixture lacks only the collection changes.

```bash
git show HEAD:config/publication.en > "$EN_SCRATCH/previous.en"
EN_DATABASE_URL="host=$EN_SCRATCH user=hanmoto_test dbname=en_previous" EN_PORT=18182 \
  EN_SCHEMA_PATH="$EN_SCRATCH/previous.en" EN_API_KEYS_READ_WRITE="hanmoto:$EN_KEY" \
  "$EN_SERVER" > "$EN_SCRATCH/en-previous.log" 2>&1 &
echo $! > "$EN_SCRATCH/en-previous.pid"
HANMOTO_TEST_EN_PREVIOUS_SCHEMA=1 HANMOTO_TEST_EN_URL=http://127.0.0.1:18182 \
  HANMOTO_TEST_EN_KEY="$EN_KEY" just management-test
```

```text
collections fail closed on the previous schema: OK
All 1 tests passed
```

Stop what you started, by the recorded IDs.

```bash
kill "$(cat "$EN_SCRATCH/en.pid")" "$(cat "$EN_SCRATCH/en-previous.pid")"
pg_ctl -D "$EN_SCRATCH/pg" -m fast -w stop
```

After each milestone, build everything, run the in-process suites that share the port, and format.

```bash
just build
just management-test
just association-test
just format
```

```text
management authorizes, publishes, and returns authority-filtered history: OK
All 1 tests passed
```

Commit at each accepted milestone with a Conventional Commits subject and these trailers.

```text
feat(authority): inherit publication roles from an En collection

MasterPlan: docs/masterplans/7-group-publications-into-collections-that-share-permissions.md
ExecPlan: docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md
Intention: intention_01majca33yepssqj61be8tjj9c
```


## Validation and Acceptance

The uncertain interface in this plan is between Hanmoto's schema and En's evaluator, two pieces developed in different repositories. Milestone 1 exercises it with a real En before anything is built on it, and that run is the required early check.

Milestone 1 is accepted when all of the following are observed against an En whose commit is recorded in this plan. `en-server check-schema config/publication.en` exits 0. The real-En mode of `just management-test` passes, which means: a subject holding only a collection role receives exactly the row of the decision matrix for that role on a linked publication; a member of a team that holds Viewer on the collection is allowed to view; a collection Owner is denied `Erase` and `Own` on the publication; the administrator is allowed `Manage` on the publication and on the collection while `holdsDirectly` and `holdsDirectlyOn` answer `Right False` for both; one `checkMany` mixing publication and collection objects returns `[True, False, True, False]`; `lookup` returns the linked publication to each role holder and nothing to the collection Owner asking for `Own`; and after the link tuple is deleted the Viewer is denied and their lookup is empty. For scale, one raw lookup page of 1,000 collected publications reports `exhausted` in under 3000 ms and the adapter's paged lookup returns all 1,000 in under 3000 ms; both times are written into Surprises & Discoveries. Before this milestone the same test fails at the first collection seed, because En refuses a tuple on the unknown type `collection` with `400 schema_violation`. The in-process suites `just management-test` and `just association-test` still pass.

Milestone 2 is accepted when the real-En mode also passes these: writing a collection's roles and policy link twice is harmless and takes effect; an agent offered as collection owner is refused and changes nothing; a join grants access and a second identical join changes nothing; a move in one call leaves exactly one `collection` tuple on the publication, with access through the old collection gone and through the new one present; `lookupCollections` returns the right sets for a Viewer, an Owner asking for `Own`, and the administrator; `readCollectionRoles` passes the Relay conformance walk at page sizes 1, 7 and 20; `releaseCollectionMembers` empties a 1,000-member collection in ten calls of 100 and then returns an empty list; and `clearCollection` twice leaves the collection with no role holder. The probe mode, run with `HANMOTO_TEST_EN_PREVIOUS_SCHEMA=1` against an En on the previous schema, passes under the test name `collections fail closed on the previous schema`: single collection checks, lookup and schema-dependent writes answer `Left AuthorityUnavailable`. The mixed batch returns `[True, False]`, relationship reads are empty and filtered deletion matches zero rows. A publication creation batch that includes a `JoinCollection` writes nothing, and the same batch without it succeeds. The pure JSON assertions show the three existing `RelationChange` encodings still decode.

Milestone 3 is accepted when the in-process mode of `just management-test` passes with the new block. Read as behavior: with the bearer token `member`, `GET /v1/publications/{shelved}` answers 403 `permission_denied`; after `member` is made Viewer of the collection that holds `shelved`, the same request answers 200 with `"capabilities": ["view"]`, `GET /v1/publications?first=100` includes `shelved`, and `PATCH /v1/publications/{shelved}` answers 403. After `member` is made Manager, `POST /v1/publications/{shelved}/archive` succeeds, and the activity entry for it has `"administrative": false`, while the administrator's `POST …/restore` entry has `"administrative": true`. After `member` is made Owner of the collection, `DELETE /v1/publications/{shelved}` answers 403 and the detail's capabilities include `manage` and not `erase`. After the membership is removed, the detail answers 403 again. The ADR file exists in the corpus's form, and ADR 010 ends with a line pointing at it.

Nothing else is required. An operator procedure for rolling the schema out to a deployment, and any user-facing route, belong to the sibling plans named in Interfaces and Dependencies.


## Idempotence and Recovery

Every code change here is additive: new constructors, new record fields, new schema declarations and new terms. No migration and no stored data is involved, and no existing route changes behavior until a collection tuple exists, which nothing in this plan writes outside a disposable En.

On an empty disposable En, restore the saved schema. If the test database contains collection tuples, prefer a fresh database. To exercise rollback on the disposable fixture, stop writers, preview both requests below with `dryRun` set to true, check their counts against the seed, then send these bodies separately to `POST /v1/relationships/delete-by-filter` in order. Require zero matches on a second preview and run `en-server check-schema` before restoring the old file.

```json
{"filter":{"objectType":"publication","relation":"collection"},"dryRun":false}
```

```json
{"filter":{"objectType":"collection"},"dryRun":false}
```

These requests destroy all collection links and grants. Never use them to roll back a populated deployment. Retain the compatible schema and drain pending work before downgrading a writer.

The disposable En and PostgreSQL live in `$EN_SCRATCH`. The real-En mode asserts exact lookup sets for fixed subject names, so it is not repeatable against the same database; make a new scratch directory for each run instead of reusing one. The probe mode and the in-process mode can be repeated freely. Stop the processes with the recorded process IDs as shown in Concrete Steps, and delete the scratch directory when done.

En applies each `POST /v1/relationships` request atomically, treats a repeated write as a no-op and a delete of an absent tuple as a no-op. Every new port function is therefore safe to retry after a lost response: `changeCollectionRelations`, a join, a leave and a move converge on the same tuples, `releaseCollectionMembers` returns only what it deleted in that call and can be repeated until it returns an empty list, and `clearCollection` deletes whatever is left. A caller that needs to know which publications were released must keep the lists it was given, because a repeat after a lost response will not return them again. That bookkeeping belongs to [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md), which should read the remaining members from PostgreSQL as well and not rely on the returned lists alone.

A journal row holding `JoinCollection` or `LeaveCollection` cannot be decoded by a server built before Milestone 2. No such row is written by this plan. Once a later plan writes them, rolling the server back past Milestone 2 requires that no unfinished membership intent remains.

If the gate fails, nothing needs undoing. Leave the schema edit on the branch uncommitted or revert it, and record the finding as Milestone 1 describes.


## Interfaces and Dependencies

This plan has no prerequisite. It is the first child of [docs/masterplans/7-group-publications-into-collections-that-share-permissions.md](../masterplans/7-group-publications-into-collections-that-share-permissions.md), whose Integration Points name it as the owner of the En schema, the authorization port, the fake authority and the ADR. Its Milestone 1 is the MasterPlan's first gate.

The external service is En from mori://shinzui/en, built from its checkout at the commit recorded during Milestone 1; the planning read was at `7ba0a8ef750ac697f145270dfd4a5bef41916fbb`. No library is added. The work uses what the packages already depend on: `aeson`, `http-client`, `relay-pagination` and `mmzk-typeid`.

At the end of this plan these exist, with these exact names, for the sibling plans to use.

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

On `ExistingCollection`, `View`, `Contribute`, `Manage` and `Erase` are En's `can_view`, `can_contribute`, `can_manage` and `can_erase`, and `Own` is `direct_erase`. `holdsDirectlyOn` asks `direct_view`, `can_publish`, `direct_manage` and `direct_erase` for the first four. `check`, `checkMany` and `requirePermission` accept the new resource and permission with their existing types. `changeRelations` accepts the two membership constructors, and a call holding both is one atomic move. `changeCollectionRelations` accepts `PutRelation`, `RemoveRelation` and `LinkPolicy` and refuses the membership constructors. An owner must be a person or a team's members; En refuses an agent, and the adapter reports that as `AuthorityUnavailable`, so a handler must reject an agent owner itself before calling.

`config/publication.en` holds the `collection` object type and the publication's `collection` relation as Milestone 1 gives them. The fake authority in `hanmoto-server/test/ManagementTest.hs` exposes two references a test can seed, `collectionRoles` and `memberships`, and answers every new port function as the schema would. [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) records the decision.

Three sibling plans consume this one. [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md) needs the whole plan: it calls `changeCollectionRelations`, `lookupCollections`, `readCollectionRoles`, `holdsDirectlyOn`, `releaseCollectionMembers` and `clearCollection`, and tests against the fake. [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md) needs `JoinCollection`, `LeaveCollection` and the inheritance itself, and owns what the activity feed and the role journal's backfill do with those two constructors; this plan only makes `roleChange` ignore them. [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md) writes the operator procedure for loading the schema before the server and cites the fail-closed behavior observed in Milestone 2. If any of these names must change during implementation, change the MasterPlan's Integration Points first and record the reason in this plan's Decision Log.

Revision 2026-12-25 — Kept M2 buildable, scoped the gate to collection work and aligned the schema probe and disposable rollback with En’s filter API.
