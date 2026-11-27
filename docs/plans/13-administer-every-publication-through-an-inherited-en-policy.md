---
id: 13
slug: administer-every-publication-through-an-inherited-en-policy
title: "Administer every publication through an inherited En policy"
kind: exec-plan
created_at: 2026-11-27T08:34:08Z
intention: "intention_01m8e23er9ede98bn24rhqtb3b"
master_plan: "docs/masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md"
provenance:
  created_by:
    model: "claude-opus-5-5"
    harness: "claude-code"
    at: 2026-11-27T08:34:08Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-27T14:12:41Z
      mode: "implement"
      note: "Implement and verify inherited standalone administrator authorization"
---

# Administer every publication through an inherited En policy

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Today every Hanmoto permission comes from a role on one publication: owner, manager, editor, commenter or viewer. Nobody can look after a whole deployment. If an owner leaves, nobody can transfer their publications. Nobody can see what has been published in a deployment, and nobody can revoke a share link on a publication where they hold no role.

After this plan, a deployment administrator exists. An operator grants the role by writing one En relationship, `publication_policy:hanmoto#administrator@person:<user id>`. From then on the administrator can do everything a manager and an owner can do on every publication, through the same routes members already use: view details and history, open any revision's content through a view grant, archive, restore, erase, label, withdraw, change roles, transfer ownership, and create or revoke share links. The one exception is publishing: an administrator cannot author revisions on a publication unless they also hold an editor-level role on it. Two new read routes give the administrator a view of the whole deployment. `GET /v1/admin/publications` pages through every publication, including archived publications and erased tombstones, with filters for status, owner and title. `GET /v1/admin/administrators` lists who holds the role. `GET /v1/session` reports the capability `administer` to an administrator, so a UI knows to show its administration screens. Every act an administrator performs through that inherited authority appears in the publication's activity feed marked `administrative: true`. That includes opening content.

To see it working, grant the relationship in a disposable En and call the API as that person. The person can open a publication they have no role on, list every publication in the deployment, and then find their visit recorded in that publication's activity as an administrative `view_granted` entry.


## Progress

- [x] 2026-11-27, M1. En commit `001c2014baaaae172cb1dac7cad842aa8c23307f` passed the standalone schema check and the live adapter tests for inherited check and paged lookup. The real Shomei and En stack verified administrator access to someone else’s publication and startup repair of missing links.
- [x] 2026-11-27, M2. Deployment catalog and administrator pages passed typed and live-En conformance. OpenAPI and the authenticated session and administrator recipe passed.
- [x] 2026-11-27, M3. The live administration recipe proved inherited archive, restore and view-grant audit. In-process tests distinguish the owner’s direct archive from inherited actions.


## Surprises & Discoveries

The original standalone team membership relation admits agents. The administrator grant instead accepts `team#administrator_member`, a person-only userset. A live En probe confirmed direct person and team administrator check and lookup, while an ordinary agent on that team was denied. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) records the rule.


## Decision Log

- Decision: Administrators are persons and team members, never agents. The relation reads `relation administrator: person, team#administrator_member`.
  Rationale: An agent acting with deployment-wide authority would let one leaked machine token read and erase every publication. Hanmoto's agents always act for an accountable person (ADR 005). A person who wants an agent's help can delegate, and the delegated token then carries that agent's own, narrower authority. Allowing agents later only widens the relation's allowed subjects, which En accepts as an additive schema change. Narrowing an existing relation is refused while live tuples use it.
  Date: 2026-11-27.

- Decision: Each publication permission is split into a `direct_<name>` permission computed from roles alone and the public `can_<name> = direct_<name> | policy->can_administer`. `can_publish` and `can_redeem` stay direct only.
  Rationale: Hanmoto must tell an administrative act from an ordinary one in order to mark it in the audit (M3). That needs a question En can answer without the arrow. Every existing check keeps the `can_` name it uses today, so no current call site changes meaning except to admit administrators. The MasterPlan's Decision Log excludes `can_publish`, so an administrator never authors content under another person's publication. `can_redeem` belongs to share links, not people.
  Date: 2026-11-27.

- Decision: Link existing publications with an idempotent reconciler that the API server starts in the background. A one-shot subcommand was considered and rejected. The reconciler tracks its progress in the table `hanmoto.publication_policy_links`.
  Rationale: `hanmoto-server` parses only Settei diagnostic modes (`hanmoto-server/app/Main.hs`), and a deployment on Nagare would need a new job and an operator step that is easy to forget. A reconciler that runs after the database compatibility check needs no operator step. It is safe on every replica because En relationship writes are idempotent; the existing En acceptance test writes the same batch twice and gets `Right ()` both times. It also heals a creation whose response was lost after the En write. Until it finishes, an administrator is simply denied on the publications it has not reached, which fails closed.
  Date: 2026-11-27.

- Decision: `GET /v1/admin/publications` is authorized by one fresh check of `can_administer` on `publication_policy:hanmoto`, and then reads `hanmoto.publication_catalog` directly. It does not intersect with an En `lookup`. This amends ADR 005's rule that "En lookup supplies the only identifiers eligible for title projection or paging".
  Rationale: `can_view = direct_view | policy->can_administer`, and every publication carries the `policy` link. So a subject that passes `can_administer` on the policy is allowed `can_view` on every linked publication, and lookup would return the whole catalog anyway. The same is not true of publications the reconciler has not reached yet; listing those is still correct, because the decision is about the deployment-wide role. Reading the catalog also lists erased tombstones, which have no En relationships left. It replaces a lookup of the size of the whole deployment with one check. The amendment is written down in a new ADR and is not left implicit.
  Date: 2026-11-27.


## Outcomes & Retrospective

The standalone En policy now controls administrator listings, publication access and inherited mutations. Administrative grants and actions produce marked activity records. Erasure retains a deployment tombstone and only the erasure activity. [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) records the policy and audit decisions.


## Context and Orientation

Hanmoto is a Haskell service that stores immutable revisions of HTML publications. Its packages are `hanmoto-api` (Servant route types and the OpenAPI document), `hanmoto-core` (domain and PostgreSQL store), `hanmoto-server` (handlers, providers and executables), `hanmoto-client` (typed client and the `hanmoto` CLI), `hanmoto-workers` and `hanmoto-migrations` (SQL migrations).

**En and its schema.** En is the relationship-based authorization service (mori://shinzui/en, source at `/Users/shinzui/Keikaku/bokuno/en`). It stores tuples of the form `object#relation@subject` and evaluates permissions from a text schema. Hanmoto's schema is `config/publication.en`. It defines `publication_policy` (whose single object `publication_policy:hanmoto` decides who may create publications through `can_create`, and who belongs to the deployment through `can_access`) and `publication`, with the relations `owner`, `manager`, `editor`, `commenter`, `viewer` and `guest`, and the permissions `can_erase`, `can_manage`, `can_publish`, `can_view_history`, `can_redeem`, `can_view`, `can_share_internal` and `can_share_external`.

**Arrows.** An arrow is a schema term written `relation->permission`. It means "follow the tuples of `relation` on this object, and ask `permission` on the objects they point to". En's parser splits arrow terms in `en-core/src/En/Schema/Parse.hs` (`splitArrow`). En plan `docs/plans/77-make-lookup-follow-recursive-usersets-the-way-check-does.md` in the En repository fixed `lookup` so that it returns every object `check` allows through arrows. All three of its milestones were done on 2026-11-13. The En repository has no release tags. Its HEAD on 2026-11-27 is `a7c3f84` (2026-11-25), and `docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md` recorded an earlier run at `5bb3f80d2bd54854c2d875bd89183d08d59b2106`.

**Schema changes in En.** En hashes the whole schema. Any edit, even an additive one, rotates the hash and invalidates outstanding consistency tokens. Hanmoto always sends `fullyConsistent`, so the rotation does not affect it. En refuses to load a schema that would strand live tuples. Removing a relation that has tuples or narrowing its allowed subjects is refused. Adding relations and permissions is safe. `en-server check-schema <file>` runs that test before a reload, and `SIGHUP` reloads `EN_SCHEMA_PATH` without a restart (En's `docs/user/service-and-operations.md`). In the disposable stacks, `tests/acceptance/standalone-management.py` boots En with `EN_SCHEMA_PATH` pointing at `config/publication.en`. `docs/user/operate-standalone.md` tells operators to load the same file.

**The Authority seam.** `hanmoto-server/src/Hanmoto/Server/Authority.hs` defines the record `Authority`. Its fields are `authenticate`, `verifyProof`, `check`, `lookup`, `resolveSubject`, `changeRelations`, `checkShare` and `changeShare`. It also defines the types `Permission` (`Create | View | ViewHistory | Publish | Manage | Erase | ShareInternal | ShareExternal`), `Resource` (`NewPublication | ExistingPublication`), `Subject`, `Relation` and `RelationChange` (`PutRelation | RemoveRelation`; it is serialized to JSON inside role intents). `hanmoto-server/src/Hanmoto/Server/En.hs` implements it against En's HTTP API. `check` sends `POST /v1/check`, with the object `publication_policy:hanmoto` for `NewPublication`. `lookup` pages `POST /v1/lookup` 100 at a time. `changeRelations` sends one `POST /v1/relationships` batch of `tuples` and `deletes`, built by the helper `tuple`, which always uses a publication object and a `Subject`. `permissionName` maps `Permission` to En names.

**Creation.** `createPublication` in `hanmoto-server/src/Hanmoto/Server/Management.hs` authorizes `Create`, reserves the identity with `Store.claimPublicationProvisioning`, writes the ownership relations with one `changeRelations` call, and then appends the creation event with `mutate`. Under ADR 005 the publication becomes visible only after its initial relationships exist.

**The handler shape.** Handlers run in `Operation a = ExceptT Failure IO a`. `route` authenticates, `authorize environment fresh caller permission resource` enforces a permission, and `failureResponse` maps `Failure` into the shared `Outcome` problem responses defined in `hanmoto-api/src/Hanmoto/Api/Result.hs`. `issueViewGrant` mints content grants after `resolveAuthorizedRevision True ...`. Mutations go through `write`, `mutate`, `changeRole` and the `lifecycle` helper inside `publicationServer`.

**Artifacts from sibling plans** (all named in `docs/masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md`). [docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md](9-conform-the-management-api-to-the-fleet-http-standards.md) supplies the problem catalog in `Result.hs`, the OpenAPI conformance tests in `hanmoto-api/test/OpenApiTest.hs`, and the Hurl workspace (`hurl-workbench.dhall`, `tests/api/`). [docs/plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) supplies four things. The first is the table `hanmoto.publication_catalog`, with columns `publication_id`, `title`, `status`, `owner`, `created_at`, `updated_at`, `current_revision`, `current_sequence` and `revision_count`, sorted `(updated_at DESC, publication_id ASC)`. The second is the Relay plumbing in `hanmoto-api/src/Hanmoto/Api/Page.hs` (`PageResponses`, the hand-written `AsUnion`, the `relay-pagination` 0.2.0.0 packages and `testConformance`). The third is `GET /v1/session` with `SessionView.capabilities :: [Text]`. The fourth is the per-publication `capabilities` computed with one En `batch-check`. [docs/plans/12-record-and-serve-publication-activity.md](12-record-and-serve-publication-activity.md) supplies the table `hanmoto.publication_activity` and `Hanmoto.Publication.Activity.recordActivity` in `hanmoto-core/src/Hanmoto/Publication/Activity.hs`, which runs inside an existing transaction. [docs/plans/11-list-collaborators-share-links-and-labels.md](11-list-collaborators-share-links-and-labels.md) decides how roles listed from En's `POST /v1/relationships/query` (a `RelayPage 20 100` route) are paginated. This plan follows the same approach for administrators.

**Relevant ADRs.** [ADR 005](../adr/005-gate-management-on-publication-authority.md) requires a verified caller and an En permission against the publication for every action, fresh decisions for mutations, En lookup for listings, and the read-write En credential only in the management workload. This plan amends it: deployment-wide administrator listings are authorized by a policy check. [ADR 006](../adr/006-bind-view-grants-to-isolated-origins.md) requires a fresh revision-specific decision before minting a grant, and administrators pass through the same decision. [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) requires descriptive rows to commit with their facts and to be removed on erasure, which governs the audit entries. [ADR 001](../adr/001-compose-one-postgresql-migration-plan.md) requires new tables in the `hanmoto` schema, added to the composed migration plan.

**Out of scope.** Kikan-En adopts Hanmoto's publication schema separately (mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6). This plan changes only the standalone schema, and the Kikan relationship schema needs a follow-up request to add the same relations. Forwarded Kikan proofs (`verifyProof`) are untouched. [MasterPlan 1](../masterplans/1-bootstrap-the-hanmoto-publication-service.md) EP-6 may add a `parent` relation to `config/publication.en`. Whichever lands second rebases onto the other and re-runs the En acceptance test. No API grants or revokes administrators. Operators write that relationship in En.


## Plan of Work

### Milestone 1: the schema, the policy link and the arrow proof

This milestone has no prerequisite and should run early. If En cannot follow the arrow in `lookup` or `batch-check`, the whole design changes. Treat the arrow proof as a prototype gate. If it fails against the En commit in use, stop and record the failure in Surprises & Discoveries. Then either raise an improvement request against mori://shinzui/en or fall back to Hanmoto-side policy checks, and choose between them with the MasterPlan's owner, since the fallback contradicts ADR 005.

Edit `config/publication.en`. On `publication_policy`, keep the existing relations and add `relation administrator: person, team#administrator_member` and `permission can_administer = administrator`. Subject lists are comma-separated, as the existing `creator: person, agent, team#member` line shows, and permission unions use `|`. On `publication`, add `relation policy: publication_policy` and rewrite the permissions as below.

```text
  permission direct_erase = owner
  permission direct_manage = owner | manager
  permission direct_view_history = owner | manager | editor
  permission direct_view = owner | manager | editor | commenter | viewer
  permission direct_share_internal = owner | manager
  permission direct_share_external = owner | manager

  permission can_erase = direct_erase | policy->can_administer
  permission can_manage = direct_manage | policy->can_administer
  permission can_publish = owner | manager | editor
  permission can_view_history = direct_view_history | policy->can_administer
  permission can_redeem = guest
  permission can_view = direct_view | policy->can_administer
  permission can_share_internal = direct_share_internal | policy->can_administer
  permission can_share_external = direct_share_external | policy->can_administer
```

Run `en-server check-schema config/publication.en` (built from the En checkout, with `EN_DATABASE_URL` pointing at an En database that already holds Hanmoto tuples) to confirm the change strands nothing.

In `Authority.hs`, add a `RelationChange` constructor `LinkPolicy`. It carries no fields. It means "this publication's `policy` is `publication_policy:hanmoto`". Old journaled intents never contain it, so decoding them is unaffected. In `En.hs`, make `changeRelations` render `LinkPolicy` as the tuple `{"object": publication:<id>, "relation": "policy", "subject": {"kind": "id", "objectType": "publication_policy", "objectId": "hanmoto"}}` beside the role tuples. In `createPublication`, append `LinkPolicy` to `relations` for both the person and the agent branches, so the link is part of the same batch as the initial ownership tuples. In the standalone En binding, add a `linkPolicies :: [PublicationId] -> IO (Either AuthorityFailure ())` field to `Authority`. It writes `LinkPolicy` tuples for up to 100 publications in one `POST /v1/relationships` call. The field is `unavailable` in `unavailableAuthority`.

Add a migration with the next free number, taken when you write it (if no other plan has merged one first, `hanmoto-migrations/migrations/application/0007-publication-policy-links.sql`), and add it to `manifest`. It creates `hanmoto.publication_policy_links (publication_id text PRIMARY KEY, linked_at timestamptz NOT NULL)`. Add a module `hanmoto-server/src/Hanmoto/Server/PolicyLinks.hs` with two parts. The first is `unlinkedPublications :: Int -> Eff es [PublicationId]`, which selects up to N ids from `hanmoto.publication_state` that are absent from `publication_policy_links` and whose status is not `Erased`, ordered by id. The second is `markLinked`. A loop `reconcilePolicyLinks :: Management -> IO ()` takes a batch, calls `linkPolicies`, marks it, and repeats until a batch is empty. After an En or database failure it logs the error and retries with capped exponential backoff, starting at one second and capped at five minutes. Start it with `async` from `serve` in `hanmoto-server/app/Main.hs`, only when standalone management is configured, after `requireCompatibleDatabase`. `createPublication` inserts the creation's row into `publication_policy_links` once its En batch succeeds, so new publications are not revisited.

Extend `hanmoto-server/test/EnAcceptance.hs`. Seed `publication_policy:hanmoto#administrator@person:admin`. Create the publication through `changeRelations` with `ownerWrites ++ [Auth.LinkPolicy]`. Then assert the following. `check (user admin)` allows `View`, `ViewHistory`, `Manage`, `Erase`, `ShareInternal` and `ShareExternal`, and denies `Publish`. `lookup (user admin) View` contains the new publication. The 100 seeded `otherPublications`, which have no policy link, do not appear for the admin until `linkPolicies` links them, and then all 101 appear. A `direct_manage` check for the admin is denied (call `/v1/check` with the raw permission name, the way the test already hand-builds `seed` tuples). Running `linkPolicies` twice returns `Right ()` both times. Also extend `tests/acceptance/standalone-management.py`: an administrator person, seeded in En with only `administrator` and `member`, reads `GET /v1/publications/<id>` for a publication someone else created and receives 200.

### Milestone 2: administrator reads

This milestone requires [docs/plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) to be complete. Before you start, confirm that `hanmoto.publication_catalog`, `Hanmoto.Api.Page` and `GET /v1/session` exist in the tree.

Add `Administer` to `Permission` and `DeploymentPolicy` to `Resource`. In `En.hs`, map `Administer` to `can_administer` and `DeploymentPolicy` to the object `publication_policy:hanmoto`. Create the vertical slice. `hanmoto-api/src/Hanmoto/Administration/Api.hs` defines `data AdministrationRoutes mode` with two fields. The first is `publications`, at `"publications" :> Credentials (RelayPage 20 100 :> QueryParam "status" CatalogStatus :> QueryParam "owner" Text :> QueryParam "q" Text :> MultiVerb 'GET ... (PageResponses "Every publication in the deployment" AdminPublicationSummary) ...)`, where `CatalogStatus` is `active | archived | erased`. The second is `administrators`, at `"administrators" :> Credentials (RelayPage 20 100 :> MultiVerb 'GET ... (PageResponses "Deployment administrators" AdministratorView) ...)`. `AdminPublicationSummary` reuses EP-10's summary fields and adds nothing that only administrators should see beyond `owner`, `status` and the erased tombstone (title and description are `null` after erasure). `AdministratorView` is `{subject :: Text, kind :: "person" | "team"}`. Mount the slice in `hanmoto-api/src/Hanmoto/Api.hs` as a new field, `administration :: mode :- "v1" :> "admin" :> NamedRoutes AdministrationRoutes`.

Add `hanmoto-server/src/Hanmoto/Administration/Handler.hs`. Both handlers authenticate with the same `route` helper, which should be exported from `Management.hs` or moved to a small shared module, and call `authorize environment True caller Auth.Administer Auth.DeploymentPolicy` first. A denial returns the existing 403 `permission_denied` problem, so non-administrators learn nothing about the deployment's size. The publications handler builds a `SortSpec` identical to EP-10's catalog sort and adds filters to the base query. `status` compares the catalog column, `owner` compares the catalog's owner key, and `q` matches the title case-insensitively with `ILIKE` and an escaped parameter. The handler then calls `paginate`. Without `status`, every status is returned. The administrators handler calls En `POST /v1/relationships/query`, filtered to the object `publication_policy:hanmoto` and the relation `administrator`. It paginates exactly as EP-11 paginates role listings. If EP-11 has not landed yet, implement the pass-through in a shared helper in `En.hs`, and record that EP-11 should reuse it. Wire `administration` into `serveRoutes` in `hanmoto-server/src/Hanmoto/Server/App.hs`.

In EP-10's session handler, add one `check` of `Administer` on `DeploymentPolicy`. On allow, append `"administer"` to `capabilities`. A denial is not an error, but an `AuthorityUnavailable` still yields 503. Per-publication capabilities already admit administrators, because EP-10's `batch-check` asks for the `can_*` names. Add an in-process test to `hanmoto-server/test/ManagementTest.hs` using the existing fixture authority. It shows that an administrator lists publications of every status in catalog order, that a non-administrator gets 403, that the filters narrow the page, and that `testConformance` passes on the administrator listing with duplicate `updated_at` values across a page boundary. Add the new paths to the served-path list in `OpenApiTest.hs`, and exempt them by name from the problem-media check as Relay routes. Regenerate `docs/openapi.json`. Write `tests/api/administration.hurl` and register it in `hurl-workbench.dhall`. Unauthenticated `GET /v1/admin/publications` returns a 401 problem document, and with an `admin_token` variable it returns a 200 connection with `pageInfo`.

### Milestone 3: the administrative audit

This milestone requires [docs/plans/12-record-and-serve-publication-activity.md](12-record-and-serve-publication-activity.md) to be complete. Confirm that `hanmoto.publication_activity` and `recordActivity` exist.

Add a migration with the next free number. It adds `administrative boolean NOT NULL DEFAULT false` to `hanmoto.publication_activity` and permits the activity kind `view_granted` (if EP-12 constrains kinds with a `CHECK` or an enum, extend it). Extend `recordActivity` and the activity DTO in EP-12's API module with `administrative :: Bool`, and add `view_granted` to the activity kind enum on the wire. The activity route then reports both fields.

Classify each act after it is authorized. Add a `directPermission :: Permission -> Maybe Text` mapping in `En.hs` (`Manage -> direct_manage`, `Erase -> direct_erase`, `ViewHistory -> direct_view_history`, `View -> direct_view`, `ShareInternal -> direct_share_internal`, `ShareExternal -> direct_share_external`, and `Nothing` for `Create`, `Publish` and `Administer`), and an `Authority` field `holdsDirectly :: Principal -> Permission -> PublicationId -> IO (Either AuthorityFailure Bool)` that checks the direct name. In `Management.hs`, after `authorize` succeeds on an inherited-capable permission for a mutation, call `holdsDirectly`. When it is `False`, the act is administrative. Pass the flag into the code that records the activity, inside the same transaction EP-12 uses. Extend `issueViewGrant` the same way. When the caller holds no direct `view`, record a `view_granted` activity entry with `administrative = true`, the revision ID and the actor, in a short transaction before returning the grant. If that write fails, return 503 and no grant, so no administrator ever views content unaudited. Members' own view grants are not recorded; the activity feed stays about changes. The extra En call happens only on administrator-capable mutations and view grants, which are rare compared with reads.

Prove it in `ManagementTest.hs`. An administrator with no role archives a publication and obtains a view grant. The activity page then shows `archived` and `view_granted`, both `administrative: true`. The owner archiving and restoring produces entries with `administrative: false`. Erasure removes the descriptive fields of these entries like any other activity, which EP-12's erasure test already covers. Extend `tests/api/administration.hurl` with the same sequence for a live server when `admin_token` and `publication` are supplied. Write the ADR "Administer publications through an inherited En policy relation" as `docs/adr/NNN-administer-publications-through-an-inherited-en-policy.md`, where `NNN` is the next free number and the corpus's existing heading and status style. It records the relation, the agent exclusion, the `direct_*` split, the `can_publish` exclusion, the reconciler, the policy-check listing (an explicit amendment of ADR 005, with one line added to ADR 005's Consequences pointing at it), and the audit rule. Update `docs/user/operate-standalone.md` to explain how an operator grants and revokes the administrator relationship, with the exact En tuple.


## Concrete Steps

Work from the repository root `/Users/shinzui/Keikaku/bokuno/hanmoto` inside `nix develop`. Build En once from its checkout and record the commit.

```bash
cd /Users/shinzui/Keikaku/bokuno/en
git rev-parse HEAD
cabal build en-server en-migrate
export EN_SERVER="$(cabal list-bin en-server)" EN_MIGRATE="$(cabal list-bin en-migrate)"
```

After migrating a scratch En database (`DATABASE_URL=<scratch en db> "$EN_MIGRATE" up`), run the schema check against it. Against a database copied from a deployment, it proves the edit is safe for that deployment.

```bash
EN_DATABASE_URL=<scratch en db> "$EN_SERVER" check-schema /Users/shinzui/Keikaku/bokuno/hanmoto/config/publication.en
```

The schema check should report no stranded relationships. The exact wording is En's. A refusal names the relation it would strand, and it means the edit removed or narrowed something it should not have.

Start a disposable En on a scratch database with the edited schema, the way `tests/acceptance/standalone-management.py` does (`EN_DATABASE_URL`, `EN_PORT`, `EN_SCHEMA_PATH=config/publication.en`, `EN_API_KEYS_READ_WRITE=hanmoto:<key>`), after `"$EN_MIGRATE" up`. Then run the En acceptance mode of the management suite.

```bash
cd /Users/shinzui/Keikaku/bokuno/hanmoto
HANMOTO_TEST_EN_URL=http://127.0.0.1:<en port> HANMOTO_TEST_EN_KEY=<key> just management-test
```

```text
standalone authority against En: OK
All 1 tests passed
```

Run the in-process suites and the contract checks after each milestone.

```bash
just management-test
cabal test hanmoto-api:hanmoto-api-openapi
just openapi && just openapi-check
just api-validate
```

Run the packaged standalone acceptance, with the binary paths exported as `docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md` describes, for M1 and again for M3.

```bash
python3 tests/acceptance/standalone-management.py
```

```text
Standalone management, delegation, authorization, and signed reads passed.
```


## Validation and Acceptance

M1 is accepted when the En acceptance test passes against a real En, with its commit hash recorded in Surprises & Discoveries. Against that En, a subject holding only `publication_policy:hanmoto#administrator` is allowed `can_view`, `can_view_history`, `can_manage`, `can_erase`, `can_share_internal` and `can_share_external`, is denied `can_publish` and `direct_manage`, and receives linked publications from `POST /v1/lookup`. Unlinked publications appear only after `linkPolicies` runs, and a second run changes nothing. A fresh server against a database that already holds publications fills `hanmoto.publication_policy_links` for every non-erased publication without any operator action. In the packaged acceptance run, the administrator opens another person's publication with HTTP 200.

M2 is accepted with the following observations. As an administrator, `curl -H "Authorization: Bearer $ADMIN" http://127.0.0.1:8080/v1/admin/publications?first=2` returns 200 with `edges`, `pageInfo.hasNextPage` and an `endCursor`. Following `after` reaches archived and erased publications. `?status=erased` returns only tombstones with `null` titles. The same request with a member token returns 403 `application/problem+json` with `code` `permission_denied`. `GET /v1/admin/administrators` lists the seeded administrator. `GET /v1/session` includes `"administer"` for the administrator and omits it for the member. The `testConformance` case passes, `OpenApiTest` passes with the new paths, `just openapi-check` shows no diff, and `tests/api/administration.hurl` passes in the workspace run.

M3 is accepted when an administrator with no role on a publication archives it and requests a view grant. The publication's activity then shows the `archived` and `view_granted` entries with `"administrative": true`, while the owner's own acts show `"administrative": false`. A forced failure of the activity write (in a test, revoke the insert privilege or use a failing fixture) yields 503 and no grant URL. The ADR exists, and ADR 005 links to it.


## Idempotence and Recovery

The schema edit is additive. If En refuses it, revert the file; no tuples have been written. To roll back after tuples exist, remove the `policy->can_administer` terms first (permissions carry no tuples) and only then the relations, after deleting their tuples with En's `delete-by-filter`. Otherwise En refuses the reload.

The reconciler is safe to run any number of times on any number of replicas. En writes are idempotent, and `markLinked` uses `INSERT ... ON CONFLICT DO NOTHING`. If it crashes mid-batch, the unmarked publications are retried on the next pass or the next boot. To force a full relink, for instance after restoring En from an older backup, run `TRUNCATE hanmoto.publication_policy_links` and restart the server. The reconciler never deletes tuples. It skips erased publications, because an erased publication keeps no relationships and no content to administer.

Both migrations are additive (a new table, then a new column with a default), so re-running the migration plan is a no-op. Granting and revoking administrators happens only in En and takes effect on the next request, since Hanmoto checks with `fullyConsistent` and caches nothing.


## Interfaces and Dependencies

Prerequisites: M1 has none. M2 requires [docs/plans/10-catalog-publications-with-relay-pagination-and-caller-capabilities.md](10-catalog-publications-with-relay-pagination-and-caller-capabilities.md) to be complete, including `hanmoto.publication_catalog`, `Hanmoto.Api.Page` and `GET /v1/session`. M3 requires [docs/plans/12-record-and-serve-publication-activity.md](12-record-and-serve-publication-activity.md) to be complete, including `hanmoto.publication_activity` and `Hanmoto.Publication.Activity.recordActivity`. The soft dependency is [docs/plans/11-list-collaborators-share-links-and-labels.md](11-list-collaborators-share-links-and-labels.md), whose pagination over En `relationships/query` the administrators listing reuses. The error tail, the problem catalog, the OpenAPI tests and the Hurl workspace come from [docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md](9-conform-the-management-api-to-the-fleet-http-standards.md). Any new problem `code` is added to that catalog and is never built by hand.

This plan defines the following interfaces, which other work consumes. In `Hanmoto.Server.Authority`, it adds `Permission(Administer)`, `Resource(DeploymentPolicy)`, `RelationChange(LinkPolicy)`, `linkPolicies :: [PublicationId] -> IO (Either AuthorityFailure ())` and `holdsDirectly :: Principal -> Permission -> PublicationId -> IO (Either AuthorityFailure Bool)`. In `config/publication.en`, it adds the `administrator` and `policy` relations, `can_administer` and the `direct_*` permissions. It owns the routes `GET /v1/admin/publications` and `GET /v1/admin/administrators` (`Hanmoto.Administration.Api.AdministrationRoutes`, served by `Hanmoto.Administration.Handler`), the session capability `"administer"`, the table `hanmoto.publication_policy_links`, and the `administrative` column and `view_granted` kind on `hanmoto.publication_activity`.

External services: En from mori://shinzui/en, at the commit recorded in M1, at least the 2026-11-13 lookup fix. Libraries are those already in the tree (`servant`, `relay-pagination` 0.2.0.0 via EP-10, `http-client`, `hasql`) plus `async` for the reconciler, which should be added to `hanmoto-server`'s executable `build-depends` if it is not already resolved. The new ADR is `docs/adr/NNN-administer-publications-through-an-inherited-en-policy.md` (next free number at implementation), which amends [ADR 005](../adr/005-gate-management-on-publication-authority.md).
