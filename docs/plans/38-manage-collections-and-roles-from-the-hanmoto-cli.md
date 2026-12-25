---
id: 38
slug: manage-collections-and-roles-from-the-hanmoto-cli
title: "Manage collections and roles from the Hanmoto CLI"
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
      at: 2026-12-25T15:14:27Z
      verdict: "changes-requested"
      note: "Protect pending publishes when a committed create is retried after collection access changes. Cover collection_conflict, initialize the member token before M1 checks and leave IR-6 closure to EP-39."
  revisions:
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T15:39:23Z
      mode: "update"
      note: "Keep pending state after ambiguous creates and later refusals. Cover initial conflicts and leave IR-6 closure to EP-39."
    - model: "gpt-6.3-astra"
      harness: "codex-cli"
      at: 2026-12-25T16:11:26Z
      mode: "implement"
      note: "Record CLI role, collection, publishing and help acceptance."
---

# Manage collections and roles from the Hanmoto CLI

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

The `hanmoto` command-line tool can publish HTML and list publications, but it cannot say who may open them. An author who wants a colleague to read a report must use the web console or write an HTTP request by hand, and an agent working in a terminal can do neither. This plan gives the CLI role commands for a single publication, which is the request recorded as IR-6 in [docs/improvement-requests/manage-publication-roles-with-the-cli.md](../improvement-requests/manage-publication-roles-with-the-cli.md), and then every collection operation the management API offers. A collection is a named group of publications that share one set of roles: grant a team Viewer on the collection once, and every publication in it opens for that team, including publications added later.

When the plan is complete, the following works from a terminal against any deployment the caller can sign in to. Each successful command below prints JSON on standard output.

```bash
hanmoto roles grant --publication pub_01kd… --principal user_01kc… --role viewer
hanmoto roles list --publication pub_01kd…
collection=$(hanmoto collection create --title "Board reviews" | jq -r .collection)
hanmoto collection roles grant "$collection" --principal team:board --role viewer
hanmoto publish ./q3-review --title "Q3 review" --collection "$collection"
hanmoto list --collection "$collection"
hanmoto roles list --publication pub_01kd… --inherited
```

You can see it working in three ways. `just management-test` drives the built `hanmoto` binary through every new command against an in-process server and passes. `hanmoto help collections` prints an offline guide to the commands. IR-6 is recorded as in progress, with evidence for every part of its acceptance criteria that an in-process server can prove. The plan that runs the live journey closes it.

This is a child plan of the MasterPlan [docs/masterplans/7-group-publications-into-collections-that-share-permissions.md](../masterplans/7-group-publications-into-collections-that-share-permissions.md), whose rule is that the CLI and the API support the same collection functionality. This plan is where the CLI catches up. It adds no route and changes no server code.


## Progress

- [x] (2026-12-25) M1. Publication roles (IR-6). `hanmoto roles list|grant|revoke --publication` drive the existing role routes, a refused change says what to check, and `CliAcceptance` proves listing, revocation, refusal and a retry with one operation key. No prerequisite.
- [x] (2026-12-25) M2. Collections. `hanmoto collection create|list|show|rename|delete|roles|transfer|activity` drive the collection routes and are proven in `CliAcceptance`. Starts when [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md) is complete.
- [x] (2026-12-25) M3. Membership and guides. `collection add|remove`, `list --collection`, `roles list --inherited` and `publish --collection` work, and the `collections` help topic, the share guide and the publishing skill describe them. Starts when [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md) is complete.


## Surprises & Discoveries

The general client automatically retries connection failures. For a collected create the CLI sends one request per invocation so that a refusal after an uncertain response can never clear the pending item.


## Decision Log

- Decision: Role names are written in lowercase on the command line and matched without regard to case. `roles list --role` accepts `owner`, `manager`, `editor`, `commenter` and `viewer`. `grant` and `revoke` accept the last four. The CLI adds no command that transfers a publication's ownership.
  Rationale: The API spells a role two ways, lowercase in the path of the listing route (`RoleName`) and capitalised in the body of a role change (`AssignableRole`). One spelling on the command line hides that, and ignoring case forgives a name copied from the console or the API reference. Ownership moves by transfer under a stronger authority, IR-6 does not ask for it on publications, and the MasterPlan's command tree has `transfer` only under `collection`.
  Date: 2026-12-23.

- Decision: The CLI sends `--principal` to the server unchanged and does not check its form.
  Rationale: The grammar of a principal belongs to the deployment's authority binding (`parseSubject` in `hanmoto-server/src/Hanmoto/Server/En.hs`). A second copy in the CLI could drift from it. It would also reject the bare names (`member`, `operator`) that the fake authority in `hanmoto-server/test/ManagementTest.hs` accepts, which would force a change to a fixture another plan owns.
  Date: 2026-12-23.

- Decision: When a role change is refused with `permission_denied`, the CLI makes one extra read of the target's detail and adds a `guidance` string to the error it prints. The server is not changed.
  Rationale: IR-6's third criterion wants a failed grant to say whether the caller's permission or the recipient's membership is at fault. The server gives the same 403 with the same words for both, and for a malformed principal. Telling them apart on the wire would show any manager who is enrolled, which is a wider decision than this plan should make. The caller's own capabilities are already readable, so the CLI can separate the cases without the server disclosing more.
  Date: 2026-12-23.

- Decision: `--collection` is recorded in the saved publish intent (`Repo.Intent`). It is refused with exit 2 whenever the publish will not create the publication. Clear pending state only on a definitive collection refusal during the initial create attempt.
  Rationale: The collection travels only in the creating request, so on any other publish it would be dropped without notice. Refusing points the user at `collection add`, which asks for the stronger authority that moving an existing publication needs. Keeping the collection in the intent lets an interrupted publish resume into the same collection and makes a retry with different options fail the existing equality check. A definite refusal lets the caller correct the target. Losing a reply can mean the publication already exists, so a resumed failure must retain both keys and the original publication ID.
  Date: 2026-12-23.

- Decision: `collection rename` without `--description` keeps the current description by reading the collection first. `--description ""` clears it.
  Rationale: The rename route takes a whole `CollectionDraft` and replaces both fields, as the publication route does. A rename that erased a description nobody mentioned would surprise. If the route as built treats an absent description as "leave it", drop the read and record that here.
  Date: 2026-12-23.

- Decision: The check that one grant repeated with one operation key records one role change reads the publication's activity through a second callback passed to `exerciseCli`. This adds one argument at the single call site in `hanmoto-server/test/ManagementTest.hs`.
  Rationale: The CLI has no command that reads a publication's activity and this plan does not add one. `ManagementTest.hs` already holds the typed client, the bearer values and the page helpers. Repeating them in `CliAcceptance.hs` would cost more than the one-line change at the call site.
  Date: 2026-12-23.

- Decision: This plan sets IR-6 to `in-progress` when M1 lands and never sets it to `completed`. IR-6 is completed only when a signed-in recipient has opened the original link and then been refused it against real Shomei and En. That check is the live journey in [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md), and that plan makes the closing edit. It depends on this plan, so this plan cannot wait for it.
  Rationale: Two of IR-6's verifications need a second person's own session through the real providers, which the in-process fixture cannot stand in for. The bundle's profile defines `completedAt` as the time acceptance evidence proved the request complete.
  Date: 2026-12-23.


## Outcomes & Retrospective

All three command groups share the same parser, role handling and acceptance fixture. The management suite passed the CLI grant, listing and revocation steps of AC-1 and AC-2, both refusal diagnostics and unchanged assignments for AC-3, and the single audit entry on replay for AC-4. It also passed the collection lifecycle and publishing assertions. Offline help, assist and the existing two-deployment repository test passed. IR-6 remains in progress for EP-39 to verify the original link under the recipient’s real session and a real enrollment refusal.


## Context and Orientation

Hanmoto is a service that stores HTML publications and serves them to the people allowed to see them. The terms this plan uses are these. A *publication* is a titled series of immutable *revisions*, identified by a `pub_…` TypeID (a prefixed, sortable identifier). A *principal* is whoever can hold authority: a person (`user_…`, the identifier the Shomei identity service issued), an agent acting for a person (`agent:user_…`), or the members of a team (`team:NAME`). A *role* is one of owner, manager, editor, commenter or viewer, held by a principal on one publication. Roles are stored as relationships in En, the authorization service (mori://shinzui/en), and Hanmoto asks En before every management act. A *deployment member* is a principal an operator has enrolled on the deployment's policy object in En. Only members can use Hanmoto or receive a role. A *collection*, introduced by the parent MasterPlan, is a titled group of publications identified by a `col_…` TypeID, with the same five roles. A publication belongs to at most one. An *inherited role* is a role a principal has on a publication because they hold it on the publication's collection. It adds to roles held directly. Ownership is never inherited: a collection's owner acts as a manager of its publications. An *operation key* is a string the client sends in the `Idempotency-Key` header of a mutating request so that repeating the request has no second effect. The CLI generates `op_…` identifiers. A *server profile* is a named deployment in the CLI's configuration file, selected with `--server NAME`. `--endpoint URL` names a deployment directly.

The repository is a Cabal project. `hanmoto-api` holds the HTTP contract as Servant record types, `hanmoto-server` implements it, and `hanmoto-client` holds the generated client (`hanmoto-client/src/Hanmoto/Client.hs`, exporting `serviceClient` and `publicationClient`) and the `hanmoto` executable. All of the executable's command handling is in `hanmoto-client/app/Main.hs`. `data Command` has one constructor per management command. `parser` builds the command tree with optparse-applicative's `hsubparser` and wraps each management command with the local helper `management name action description`. `execute` matches on `Command`, calls the server through `call connection (…)`, and prints the reply with `printJson`. A new command reuses these helpers: `validatePublication` (rejects a malformed `pub_…` with the local failure "Invalid publication identity"), `newOperation` (a fresh `op_…` key), `collectPages` (walks every page of a list route, 100 entries at a time, into one list), and the option builders `operationOption`, `publicationOption`, `textOption` and `urlPieceOption`. Failures are values of `data Failure = Local !Text | Remote !Problem | RemotePageError !RelayPageError`, and `die` prints one as a JSON object on standard error and exits 1. A command line that does not parse exits 2 with a fixed plain line, "Invalid command or configuration arguments. See hanmoto --help", printed by `configExit` from `hanmoto-client/app/CliConfig.hs`. A custom option reader's own message is not shown. `Main.hs` imports the fields of `ServiceApi` by name (`Hanmoto.Api (ServiceApi (management, session))`), so a new top-level route group needs its field added to that import.

The role routes M1 drives already exist, in `hanmoto-api/src/Hanmoto/Api/Publication.hs` and `hanmoto-api/src/Hanmoto/Api/Publication/Access.hs`. `listRoles` (operationId `listPublicationRoles`, `GET /v1/publications/{publication}/roles/{role}`) takes a `RoleName` (`OwnerRole | ManagerRole | EditorRole | CommenterRole | ViewerRole`, lowercase in the path) and pages `RoleAssignment {subject, subjectKind, role}` objects, where `subjectKind` is `person`, `agent` or `team`. `setRole` (operationId `setPublicationRole`, `PUT /v1/publications/{publication}/roles`) takes `RoleRequest {principal, role, present}`. Its `role` is an `AssignableRole` (`Manager | Editor | Commenter | Viewer`, capitalised in JSON), and `present` is true to grant and false to revoke. It answers `MutationResult`. With `api = publicationClient publication`, the client calls are `api.listRoles ViewerRole token Nothing page` and `api.setRole token Nothing (Just key) (RoleRequest principal Viewer True)`. Both routes need the manage permission, and `setRole` checks it fresh. In `hanmoto-server/src/Hanmoto/Server/Management.hs`, `changeRole` replays a repeated key that carries the same request, answers 409 `operation_key_conflict` for the same key with a different request, and reports `changed: true` for any applied request, even when the principal already held the role.

One server behavior shapes this plan. A role change is refused with the same answer, 403 `permission_denied` with the detail "The caller has no permission for this operation", in three different situations: the caller lacks manage, the principal is not in a recognised form, or the recipient of a grant is not a deployment member. The last two come from `resolveSubject` in `hanmoto-server/src/Hanmoto/Server/En.hs`, which checks membership only when a role is being granted. A revoke checks only the form, so a departed member's role can still be removed. The publication's detail route (`detail`, operationId `getPublication`) returns a `capabilities` list that contains `manage` when the caller has it. That list is how the CLI will tell the first situation from the other two.

The CLI is tested by `hanmoto-server/test/CliAcceptance.hs`, a module of the test suite `hanmoto-server-management`, whose main module is `hanmoto-server/test/ManagementTest.hs`. `ManagementTest` starts the real server in process against PostgreSQL, with a fake authority in place of Shomei and En, and calls `exerciseCli port callback`. `exerciseCli` runs the built `hanmoto` binary with `--endpoint` and `--token-file` and asserts on the exit code, standard output and standard error. Its helpers are `success` and `successAs` (exit 0, empty standard error, decoded standard output) and `run` and `runAs` (the raw triple). The fake authority's bearer tokens are words: `agent` is an agent named `operator` whose accountable owner is the person `owner`, `member` is the person `member`, and `owner` is the person `owner`. Its principals are the same bare words. It refuses any name it does not know, which models a recipient who is not a deployment member. By the time new checks can run, the agent has published "CLI report" and the callback has made `operator` a manager of it. Run the suite with `just management-test` inside `nix develop` with PostgreSQL started as README.md describes (`process-compose --no-server -f process-compose.yaml up`). The suite builds the `hanmoto` executable itself.

Offline guides live in `hanmoto-client/help/*.md` and are embedded at compile time by the `topics` list in `hanmoto-client/app/Help.hs`, one `Topic name summary` entry per file. The files are plain text with UPPERCASE section headings, wrapped prose and command examples indented two spaces. `tests/acceptance/cli-help.py` (`just cli-help-test`) fails unless the files and the registered topics are the same set and `hanmoto help NAME` prints the file byte for byte. `tests/acceptance/cli-assist.py` (`just cli-assist-test`) checks that the agent-assist preview lists the same topics. `agents/skills/hanmoto-publish/SKILL.md` is the skill agents load to publish with the CLI.

The publish command matters for M3. The request that creates a publication is built in exactly one place, `publishBundle` in `Main.hs`. When its `createKey` argument is present it calls `api.create token Nothing (Just create) (PublicationDraft intent.title Nothing)` before uploading anything. `createKey` is present only when the CLI itself chose a fresh publication identifier, which happens in `publishOne` and in `publishFromRepository`. With `--publication`, a remembered binding or an adopted publication it is absent. Inside a Git worktree, `publishFromRepository` first saves the operation to private state (`.git/hanmoto/pending.json`, written by `hanmoto-client/app/Repository.hs`) as a `Repo.Pending` holding both keys and a `Repo.Intent`, so that an interrupted publish can resume. A retry must present an equal `Intent` or it is refused with "A pending publish on … needs its original account, input and options." Today only a `current_conflict` removes a pending operation.

M2 and M3 drive routes that do not exist yet. [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md) adds the collection routes in a new module `hanmoto-api/src/Hanmoto/Collection/Api.hs`, mounts them as the `collections` field of `ServiceApi` in `hanmoto-api/src/Hanmoto/Api.hs`, and adds `collectionClient` to `hanmoto-client/src/Hanmoto/Client.hs`. [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md) adds the membership routes and shapes to `hanmoto-api/src/Hanmoto/Api/Publication.hs`, a `collection` query parameter on the publication listing, a nullable `collection` on `PublicationSummary` and an optional `collection` on `PublicationDraft`. It also updates the existing uses of those types in `Main.hs` so the build stays green. The operationIds, paths and JSON shapes are fixed by the MasterPlan's Integration Points and are repeated under Interfaces and Dependencies below. The Haskell record field names are chosen by those two plans, so read them from the code when the milestone starts.

Six ADRs constrain the work. [ADR 020](../adr/020-keep-cli-discovery-and-assist-outside-management.md) gives the CLI one root parser and one embedded registry of help topics that also feeds agent assist, so new commands go into `parser` and the new guide into `topics`. [ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) binds the CLI's saved state to the selected deployment and defines the pending file M3 extends. [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) defines the problem JSON the CLI prints on standard error. [ADR 012](../adr/012-list-role-holders-from-en-with-delegated-pagination.md) has role holders listed from En with En's own pagination. The route takes one role, which is why listing every role is five listings. [ADR 005](../adr/005-gate-management-on-publication-authority.md) and [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) define the manage permission and the administrator's access that the guidance text refers to. [EP-35](35-inherit-publication-roles-from-an-en-collection-relation.md) verifies [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md). Read it before M2. This plan is expected to need no ADR of its own, because it adds commands inside decisions already recorded.

IR-6 has four acceptance criteria, restated under Validation and Acceptance. A second request, IR-7 in [docs/improvement-requests/manage-deployment-membership-with-the-hanmoto-cli.md](../improvement-requests/manage-deployment-membership-with-the-hanmoto-cli.md), asks for `hanmoto members` commands that enroll people and check membership. [docs/plans/34-manage-deployment-membership-with-the-hanmoto-cli.md](34-manage-deployment-membership-with-the-hanmoto-cli.md) plans it outside this MasterPlan and edits the same `Main.hs`. Neither plan blocks the other. Preserve both sets of parser, help, fixture and acceptance changes. The second integration reruns management, CLI help and assist checks. Until IR-7 ships, enrollment is an operator action, described under "Prepare identity and storage" in [docs/user/operate-standalone.md](../user/operate-standalone.md).


## Plan of Work

The work is three milestones in `hanmoto-client/app/Main.hs`, each proven by new checks in `hanmoto-server/test/CliAcceptance.hs`. Every command follows the conventions already in that file: JSON on standard output, a problem object on standard error with exit 1, and an optional `--operation-key KEY` on every command that changes something, defaulting to `newOperation`.

### Milestone 1: publication roles

M1 delivers IR-6 on routes that already exist, so it can start at once. At its end `hanmoto roles` has three subcommands, a refused change tells the caller what to check, and `just management-test` proves it.

```text
hanmoto roles list   --publication PUB [--role ROLE]
hanmoto roles grant  --publication PUB --principal PRINCIPAL --role ROLE [--operation-key KEY]
hanmoto roles revoke --publication PUB --principal PRINCIPAL --role ROLE [--operation-key KEY]
```

Add a `roles` group beside `list` in `parser`. Write the role handling once and parameterise it by what the roles are on, because M2 reuses it for collections and M3 for inherited holders. A small sum type is enough, with a publication case now and collection and inherited cases later. Read `--role` with two small readers that lowercase their argument. One yields a `RoleName` and accepts all five names. The other yields an `AssignableRole` and accepts `manager`, `editor`, `commenter` and `viewer`, so `owner` on `grant` or `revoke` is a parse error and exits 2. Say which names each accepts in the option's help text, since the parse error itself is the fixed line. Pass `--principal` through unchanged.

`roles list` validates the publication. Then, for the one role given, or for owner, manager, editor, commenter and viewer in that order when none is given, it calls `collectPages connection "role" (\page -> api.listRoles role token Nothing page)` and prints the concatenation as one JSON array of `RoleAssignment` objects. A publication with no holders of the requested role prints `[]`. `roles grant` and `roles revoke` build `RoleRequest principal role True` or `False`, call `api.setRole token Nothing (Just key) request`, and print the `MutationResult`.

Make a refusal actionable. Add a failure constructor, for example `Advised !Problem !Text`, which `die` prints as the problem's JSON object with one added key, `guidance`, and exit 1. When `setRole` fails with the code `permission_denied`, read the publication's detail once with `api.detail token Nothing` and choose the text.

- If that read is itself refused, or `capabilities` lacks `manage`, the caller is at fault: "You need manage authority on this publication to change its roles. Be its owner or one of its managers, or a deployment administrator. `hanmoto list --relation managed` lists what you can manage."
- If `manage` is present on a grant, the recipient is at fault: "Hanmoto did not accept PRINCIPAL as a recipient. Give the Shomei principal ID as user_… for a person, agent:user_… for an agent or team:NAME for a team. A person or agent must already be a member of this deployment, and enrolling one is an operator action. Retry the same command once they are enrolled."
- If `manage` is present on a revoke, which the server does not check for membership: "Hanmoto did not recognise PRINCIPAL. Give the principal exactly as `hanmoto roles list` prints it."
- If the read fails for any other reason, print the caller text followed by the recipient text.

Every other failure is printed as it is today. If [docs/plans/34-manage-deployment-membership-with-the-hanmoto-cli.md](34-manage-deployment-membership-with-the-hanmoto-cli.md) has landed, end the recipient text by naming the membership check command it shipped.

In `hanmoto-server/test/CliAcceptance.hs`, add the M1 checks listed under Validation and Acceptance after the existing `grantManager first` step. Move `Bytes.writeFile memberToken "member\n"` from the later member-page setup to the initial token setup before that step. Keep the member-page publication where it is. `exerciseCli` gains a second callback of type `Text -> IO [RoleChangeView]`. The call site in `hanmoto-server/test/ManagementTest.hs` supplies it from the owner's `activity` listing filtered with `ActivityKindParam "role_changed"`, a pattern that file already uses. Revoke what the checks grant, so that the listing assertions later in `exerciseCli` still hold.

Finally set `status: in-progress` and `targetPlan: mori://shinzui/hanmoto/plans/38-manage-collections-and-roles-from-the-hanmoto-cli` in IR-6's frontmatter and add an Update line to `docs/improvement-requests/log.md`.

### Milestone 2: collections

M2 starts when [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md) is complete. Confirm that first: `docs/openapi.json` contains the nine operationIds `listCollections`, `createCollection`, `getCollection`, `renameCollection`, `deleteCollection`, `listCollectionRoles`, `setCollectionRole`, `transferCollectionOwner` and `listCollectionActivity`, and `hanmoto-client/src/Hanmoto/Client.hs` exports `collectionClient`. At the end of M2 a person can create a collection, describe it, share it, hand it over and delete it without leaving the terminal.

```text
hanmoto collection create --title TITLE [--description TEXT] [--collection COLLECTION] [--operation-key KEY]
hanmoto collection list [--relation RELATION] [--query TEXT]
hanmoto collection show COLLECTION
hanmoto collection rename COLLECTION --title TITLE [--description TEXT] [--operation-key KEY]
hanmoto collection delete COLLECTION [--operation-key KEY]
hanmoto collection roles list COLLECTION [--role ROLE]
hanmoto collection roles grant|revoke COLLECTION --principal PRINCIPAL --role ROLE [--operation-key KEY]
hanmoto collection transfer COLLECTION --owner PRINCIPAL [--operation-key KEY]
hanmoto collection activity COLLECTION
```

Add `collections` to the `ServiceApi` import and `collectionClient` to the `Hanmoto.Client` import. Add two helpers beside `publicationId` and `validatePublication`: one generates a `col_…` identifier with `KindID.genKindID @"col"`, the other checks a supplied one with `KindID.parseText @"col"` and fails locally with "Invalid collection identity". Every command that takes COLLECTION validates it before calling the server.

`create` works as a first publish does. The CLI chooses the identifier, unless `--collection` supplies one, and sends `CollectionDraft` with a key. It prints the `CollectionResult`, whose `collection` field is what a script captures. A script that must be able to repeat a create safely passes both `--collection` and `--operation-key`. `list` collects every page with `collectPages connection "collection" …` and prints an array of `CollectionSummary`. The plan for the routes reuses `PublicationRelationFilter` for `relation`, so `--relation` can reuse `urlPieceOption` exactly as `hanmoto list` does. `show` prints the `CollectionDetail`, including the caller's `capabilities`. `rename` reads the collection first when `--description` is absent and resends the current description, so that only the title changes. `delete` prints the `CollectionResult`. Its help text says that deleting a collection releases its publications and never erases them.

`collection roles` reuses the M1 code with a collection target: the same readers, the same output shapes, the same `RoleRequest`. On `permission_denied` the extra read is `getCollection`, and the caller text names the collection: "You need manage authority on this collection to change its roles. Be its owner or one of its managers, or a deployment administrator. `hanmoto collection list --relation managed` lists what you can manage." A caller who cannot see the collection at all receives 404 `collection_unavailable`, which is printed unchanged. `transfer` sends `TransferOwnership`. The server refuses an agent as owner, and the CLI prints that problem as it is. `activity` collects every page and prints an array of `CollectionActivityEntry`.

Add the M2 checks to `CliAcceptance.hs` after the M1 block. They run mostly as the person `member`, who may create, and they need a third token file holding `owner`.

### Milestone 3: membership and guides

M3 starts when [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md) is complete. Confirm that `docs/openapi.json` contains `setPublicationCollection`, `clearPublicationCollection` and `listInheritedPublicationRoles`, that `listPublications` has a `collection` query parameter, and that `PublicationDraft` and `PublicationSummary` in `hanmoto-api/src/Hanmoto/Api/Publication.hs` have a `collection` field. At the end of M3 the CLI covers the whole collection surface, the guides describe it, and IR-6 remains `in-progress` until EP-39 verifies the live recipient journey.

```text
hanmoto collection add COLLECTION --publication PUB [--operation-key KEY]
hanmoto collection remove --publication PUB [--operation-key KEY]
hanmoto list --collection COLLECTION            (beside --status, --relation and --query)
hanmoto roles list --publication PUB --inherited [--role ROLE]
hanmoto publish PATH … --collection COLLECTION
```

`collection add` sends `CollectionMembership` to `setPublicationCollection` and prints the `MembershipResult`. Adding a publication that is already in another collection moves it. `collection remove` calls `clearPublicationCollection` and prints the `MembershipResult`, whose `collection` is null. When `add` is refused with `permission_denied`, read the publication's detail and the collection's detail and say which authority is missing: manage on the publication, or Editor, Manager or Owner on the collection. `list --collection` passes the validated identifier as the new query parameter. Each summary it prints now carries a `collection` object or null. `roles list --inherited` switches the listing to `listInheritedPublicationRoles`, with the same `--role` handling and the same output shape. It prints the holders the publication's collection contributes, and `[]` when the collection has no holder of the role. For a publication that is in no collection the route answers 404 `collection_unavailable`, which the CLI prints unchanged with exit 1. Extend the M1 caller text for publications to add "or hold Owner or Manager on its collection".

`publish --collection` places a new publication in a collection in the same request that creates it. This is the only way an agent's publication reaches a collection without help, because an agent is only an editor of what it creates and `collection add` needs manage. Add `collection :: Maybe Text` to `PublishOptions` and, as the last field, to `Repo.Intent` in `hanmoto-client/app/Repository.hs`. `publishIntent` copies it, and `publishBundle` passes `intent.collection` in the `PublicationDraft` it already builds. Three rules complete it.

- A publish with `--collection` that will not create the publication is refused before anything is sent or saved. That is the case whenever `createKey` is absent: an explicit `--publication`, a remembered binding, or an adopted publication. Add a failure constructor, for example `Usage !Text`, that `die` hands to `configExit 2`. The line reads "--collection applies only when this publish creates the publication. To place an existing publication, run: hanmoto collection add COLLECTION --publication PUBLICATION", with both identifiers filled in.
- A retry behaves as any publish retry does. The create request is resent with the same create key and the same draft, and the server replays it. In a worktree the saved `Intent` now includes the collection, so a retry that changes or drops `--collection` is refused by the existing equality check. A pending file written before this change has no `collection` key and decodes as `Nothing`, so the file's version number stays 1.
- A create refused because of the collection explains itself and must not strand a worktree. When the creating request names a collection and fails with `permission_denied`, `publishBundle` raises it with the guidance "Publishing into a collection needs permission to create publications and Editor, Manager or Owner on that collection. `hanmoto collection show COLLECTION` lists your capabilities on it." When it fails with `collection_unavailable`, the guidance is "Hanmoto has no collection COLLECTION that you can see. `hanmoto collection list` lists the ones you can." For `collection_conflict`, explain that a collection change is in progress and advise retrying after it settles.

Pass an explicit first-attempt flag into `resume` from the branch that has just saved a new pending item. The branch loading `currentPending` always passes false. Classify these three replies only around `api.create` with a collection, before preparing any upload. On a definitive first-attempt 403 `permission_denied`, 404 `collection_unavailable` or 409 `collection_conflict`, remove only that pending item. Keep the operation for a lost response, 5xx, failure after create, or any of these three errors on a resumed attempt. Preserve the existing separate `current_conflict` behavior. For an uncertain retry print the saved publication ID and advise retrying with the original account, input and options. EP-37 checks an existing creation receipt before current collection access. Replaying a successful create never reattaches a publication moved or released since.

Then write the guides. Add `hanmoto-client/help/collections.md` in the style of the other topics and register it in `topics` in `hanmoto-client/app/Help.hs` with the summary "Manage roles and group publications into collections". It covers these subjects in this order.

1. Granting, listing and revoking a role on one publication.
2. Where a principal ID comes from, and how to verify a grant by listing it. A person's ID is the `owner` field of their own publications in `hanmoto list --relation owned` and the `subject` field in `hanmoto roles list`, and the operator who enrolled them has it too.
3. What to check when a grant is refused: the caller's `capabilities`, and the recipient's enrollment, which is an operator action.
4. Creating a collection and granting roles on it.
5. Publishing into a collection, and the rule that `--collection` applies only to a publish that creates the publication.
6. Adding, moving and removing existing publications, and the authority each needs.
7. What inheritance gives and does not give. Ownership is not inherited, and deleting a collection releases its publications.

In `hanmoto-client/help/share.md`, rewrite the paragraph under SHARE WITH MEMBERS to name `hanmoto roles grant --publication PUB --principal PRINCIPAL --role viewer` and to point at `hanmoto help collections`. In `agents/skills/hanmoto-publish/SKILL.md`, extend the closing advice about giving viewers a link with the role commands, `publish --collection`, and the fact that an agent cannot move an existing publication into a collection unless it manages that publication.

Leave IR-6 `in-progress`, under the rule in the Decision Log. Its closing edit belongs to [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md): when its live journey has shown a signed-in recipient opening the original link after `hanmoto roles grant` and being refused after `hanmoto roles revoke`, that plan sets `status: completed`, `completedAt` and `resolution` in [docs/improvement-requests/manage-publication-roles-with-the-cli.md](../improvement-requests/manage-publication-roles-with-the-cli.md) and adds an Update line to `docs/improvement-requests/log.md`, following the completed request in `docs/improvement-requests/list-share-links-across-publications.md`. Record in this plan's Outcomes & Retrospective which criteria the in-process checks proved, so that plan can cite them.


## Concrete Steps

Run everything from the repository root inside `nix develop`. The management suite needs PostgreSQL, so start it in a second terminal first.

```bash
process-compose --no-server -f process-compose.yaml up
```

Before M2 and again before M3, confirm the prerequisite routes exist. The first command prints nine operationIds once the collection routes have landed and twelve once the membership routes have, and the second prints the client's export.

```bash
grep -o '"operationId": *"[A-Za-z]*\(Collection\|Inherited\)[A-Za-z]*"' docs/openapi.json | sort -u
grep -n "collectionClient" hanmoto-client/src/Hanmoto/Client.hs
```

After each milestone's edits, build the executable and read the help.

```bash
cabal build exe:hanmoto
"$(cabal list-bin exe:hanmoto)" --help
"$(cabal list-bin exe:hanmoto)" roles grant --help
"$(cabal list-bin exe:hanmoto)" collection --help
```

When all three milestones are in, the root help keeps its usage line and global options, and its command list reads as follows. `roles` appears after M1 and `collection` after M2.

```text
Available commands:
  help                     Read offline help topics
  agent                    Get interactive publishing assistance
  publish                  Publish a file or directory
  list                     List publications you can see
  roles                    List, grant or revoke publication roles
  collection               Group publications and share them together
  revisions                Read revision history or a label
  current                  Move the current revision
  share                    Create or revoke a guest link
  associate                Associate a publication with a Mori project and slug
  dissociate               Remove a publication's Mori project association
  auth                     Manage personal sign-in
```

`hanmoto collection --help` lists `create`, `list`, `show`, `rename`, `delete`, `roles`, `transfer` and `activity` after M2, and `add` and `remove` as well after M3.

Then run the suites. `just management-test` is the main proof for all three milestones. The other two matter from M3, when the help topic is added.

```bash
just management-test
just cli-help-test
just cli-assist-test
just format
```

Against a deployment you can sign in to, the role commands of M1 behave like this. Long values are shortened with an ellipsis.

```text
$ hanmoto roles grant --publication pub_01kd… --principal user_01kc… --role viewer
{"publication":"pub_01kd…","changed":true,…}
$ hanmoto roles list --publication pub_01kd… --role viewer
[{"subject":"user_01kc…","subjectKind":"person","role":"viewer"}]
$ hanmoto roles grant --publication pub_01kd… --principal user_01zz… --role viewer; echo "exit $?"
{"status":403,"code":"permission_denied","detail":"The caller has no permission for this operation",…,"guidance":"Hanmoto did not accept user_01zz… as a recipient. …"}
exit 1
$ hanmoto roles revoke --publication pub_01kd… --principal user_01kc… --role viewer
{"publication":"pub_01kd…","changed":true,…}
```

The collection commands of M2:

```text
$ hanmoto collection create --title "Board reviews"
{"collection":"col_01ke…","changed":true}
$ hanmoto collection roles grant col_01ke… --principal team:board --role viewer
{"collection":"col_01ke…","changed":true}
$ hanmoto collection show col_01ke…
{"summary":{"collection":"col_01ke…","title":"Board reviews","description":null,"owner":"user_01kc…","createdAt":"…","updatedAt":"…","publicationCount":0},"capabilities":["view","contribute","manage","delete"]}
$ hanmoto collection activity col_01ke… | jq -r '.[].kind' | sort
created
role_changed
```

The membership commands of M3:

```text
$ hanmoto publish ./q3-review --title "Q3 review" --collection col_01ke…
{"publication":"pub_01kf…","sequence":1,…}
$ hanmoto collection add col_01ke… --publication pub_01kd…
{"publication":"pub_01kd…","collection":"col_01ke…","changed":true}
$ hanmoto list --collection col_01ke… | jq length
2
$ hanmoto roles list --publication pub_01kd… --inherited --role viewer
[{"subject":"team:board","subjectKind":"team","role":"viewer"}]
$ hanmoto publish ./q3-review --publication pub_01kd… --collection col_01ke…; echo "exit $?"
--collection applies only when this publish creates the publication. To place an existing publication, run: hanmoto collection add col_01ke… --publication pub_01kd…
exit 2
$ hanmoto collection remove --publication pub_01kd…
{"publication":"pub_01kd…","collection":null,"changed":true}
```

When IR-6's frontmatter or the bundle log changes, validate the bundle. `just docs-check` does not cover it.

```bash
okf validate docs/improvement-requests --profile docs/improvement-requests/profile.dhall --profile-enforce --log-enforce
```

The expected output is `OK: 7 concepts (okf_version 0.2)`, or a higher count if requests were added meanwhile.

Commit each milestone separately with a Conventional Commits message, for example `feat(cli): manage publication roles`, `feat(cli): manage collections` and `feat(cli): place publications in collections`. Other agents commit to this repository at the same time, so stage the files you changed by path.


## Validation and Acceptance

Each milestone is accepted when `just management-test` passes with that milestone's checks added to `exerciseCli` in `hanmoto-server/test/CliAcceptance.hs`. Every check runs the built binary and asserts on its exit code and both output streams. In the fixture a principal is a bare word, so `member`, `operator` and `owner` stand where a real deployment has `user_…` and `agent:user_…`, and `stranger` stands for someone who is not a deployment member. PUB below is the "CLI report" publication, which the agent manages by the time the checks run.

### Milestone 1 and IR-6

IR-6 states four criteria. AC-1: an authorized manager grants Viewer to an enrolled person with the CLI's existing sign-in, verified by the recipient opening the original link while signed in as themselves. AC-2: the manager lists role holders and revokes a direct Viewer assignment, verified by the assignment being absent and the recipient's next request for the link being denied. AC-3: a grant by a caller without management permission, and a grant to a person without membership, both fail with a nonzero exit, leave assignments unchanged and give guidance. AC-4: repeating a grant with the same operation key leaves one assignment and one recorded role change.

The M1 checks, in order:

1. As the agent, `roles grant --publication PUB --principal member --role viewer --operation-key cli-role-retry` succeeds and prints a `MutationResult` naming PUB. `roles list --publication PUB --role viewer` prints an array holding exactly one entry for `member`, with `subjectKind` `person` and `role` `viewer`. This is the listing half of AC-2 and the granting half of AC-1.
2. The same grant with the same key succeeds again. The viewer listing still holds one entry for `member`, and the callback reports exactly one `role_changed` entry that grants `member` the viewer role. This is AC-4.
3. The same key with `--role editor` exits 1 with the code `operation_key_conflict` and empty standard output.
4. `roles list --publication PUB` with no `--role` prints one array whose roles appear in the order owner, manager, editor, commenter, viewer, and which contains `owner` as owner, `operator` as manager and `member` as viewer. `--role VIEWER` is accepted and prints the same as `--role viewer`.
5. As `member`, who can now view PUB but not manage it, `roles grant --publication PUB --principal owner --role editor` exits 1 with the code `permission_denied` and a `guidance` that contains "manage authority". As the agent, `roles grant --publication PUB --principal stranger --role viewer` exits 1 with `permission_denied` and a `guidance` that contains "member of this deployment". After both, the full listing is unchanged. This is AC-3.
6. `roles grant --publication PUB --principal member --role owner` exits 2 with empty standard output, and `roles list --publication not-an-id` exits 1 with the code `cli_error`.
7. `roles revoke --publication PUB --principal member --role viewer` succeeds, and the viewer listing no longer contains `member`. This is the revoking half of AC-2.

Two verifications cannot run here, because they need a second person's own session through real Shomei and En: the recipient opening the original link after the grant (AC-1), and being denied after the revoke (AC-2). They run in the live journey of [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md), which must drive `hanmoto roles grant` and `hanmoto roles revoke` themselves. The same journey should grant to a real `user_…` who is not enrolled and observe the recipient guidance, since the fixture only models that refusal.

### Milestone 2

1. As `member`, `collection create --title "Board reviews" --description "Quarterly packs"` prints a `CollectionResult` whose `collection` begins with `col_` and whose `changed` is true. Repeating a create with the same `--collection` and `--operation-key` prints the same identifier. `collection create --title X --collection not-an-id` exits 1 with `cli_error` and sends nothing.
2. `collection list` and `collection list --relation owned` contain the collection with its title. As the agent, `collection list` does not contain it and `collection show COLLECTION` exits 1 with `collection_unavailable`.
3. `collection show COLLECTION` prints a detail whose `capabilities` include `manage` and whose `summary.publicationCount` is 0.
4. `collection rename COLLECTION --title "Board packs"` succeeds, and `show` then reports the new title and the unchanged description. `rename … --title "Board packs" --description ""` clears the description.
5. `collection roles grant COLLECTION --principal operator --role editor` succeeds. `collection roles list COLLECTION` contains `member` as owner and `operator` as editor. As the agent, `collection list` now contains the collection, and `collection roles grant COLLECTION --principal owner --role viewer` exits 1 with `permission_denied` and a `guidance` that contains "manage authority on this collection". As `member`, a grant to `stranger` exits 1 with a `guidance` that contains "member of this deployment".
6. `collection activity COLLECTION` prints an array whose kinds include `created`, `renamed` and `role_changed`.
7. `collection transfer COLLECTION --owner owner` succeeds, and `collection show` read with the `owner` token reports `summary.owner` as `owner`.
8. With the `owner` token, `collection delete COLLECTION` succeeds, and `collection show COLLECTION` then exits 1 with `collection_unavailable`.

### Milestone 3

1. `member` creates a second collection and grants `operator` editor on it. As the agent, `publish FILE --title "Collected" --collection COLLECTION` succeeds. As `member`, `list --collection COLLECTION` prints exactly that publication, and its `collection.collection` is the identifier.
2. As `member`, who owns the collection and so manages its publications, `roles list --publication NEW --inherited` contains `operator` as editor and `member` as owner, and `roles list --publication NEW --inherited --role viewer` prints `[]`.
3. As the agent, `publish FILE --publication PUB --collection COLLECTION` exits 2 with empty standard output and a line on standard error that contains "hanmoto collection add". `revisions --publication PUB` shows that no revision was added.
4. As `member`, `collection add COLLECTION --publication PUB` exits 1 with `permission_denied` and a `guidance` that names manage on the publication. As the agent, who manages PUB and is an editor of the collection, the same command prints a `MembershipResult` whose `changed` is true, and `list --collection COLLECTION` then holds two publications.
5. As the agent, `collection remove --publication PUB` prints a `MembershipResult` whose `collection` is null, and the listing holds one publication again. `roles list --publication PUB --inherited` then exits 1 with `collection_unavailable`, because PUB is in no collection.
6. `member` creates a third collection and grants nothing. As the agent, `publish FILE --title "Refused" --collection THIRD` exits 1 with `collection_unavailable`, and `list --query Refused` prints `[]`.
7. `just cli-help-test` and `just cli-assist-test` pass with the new topic, and `hanmoto help collections` prints `hanmoto-client/help/collections.md`.

The worktree rules of `publish --collection`, including preserving an uncertain retry and clearing only a definitive first refusal, cannot be reached from `exerciseCli`, because it runs outside a Git worktree with no terminal. Where the provider binaries named in `tests/acceptance/standalone_stack.py` are available, run `just repository-publish-test` to show that the existing pending-state behavior is unchanged. Exercising these rules belongs to [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md), which adds lost-reply, changed-access and first-refusal cases to `tests/acceptance/repository-publish.py`. Its live journey also covers these: an agent publishing into a collection it was given Editor on, `collection add` and `collection remove`, `list --collection`, `roles list --inherited`, and a collection role granted to a team.

One addition would help but is not required here. No CLI command prints the caller's own principal ID, so the guide tells a recipient to read it from a publication they own or to ask the operator. A `hanmoto auth whoami` over the existing session route would close that gap. It is outside the MasterPlan's command tree and is left as a proposal.


## Idempotence and Recovery

Every edit in this plan is additive and can be repeated. The builds and suites change nothing outside the build directory and a temporary directory, and `just management-test` runs against a fresh database each time.

The commands themselves are safe to repeat in the way the API makes them safe. A read can be repeated freely. A change sent again with the same `--operation-key` replays the first result, and the same key with different arguments is refused with `operation_key_conflict`. A role change without a key gets a fresh one each time, so repeating it applies the same grant or revoke again, which leaves one assignment but records a second activity entry. Pass a key when the record matters. The extra read after a refused role change is a read and has no effect.

Three situations need care. First, `collection create` without `--collection` chooses a new identifier on every run, so a script that reruns it after a lost reply creates a second collection. Pass `--collection` and `--operation-key` together, or delete the duplicate with `collection delete`. Second, `collection delete` cannot be undone. It erases nothing, but the collection's roles stop reaching its former publications at once, and restoring access means creating a collection and adding the publications again. Third, an interrupted `publish --collection` in a worktree resumes from `.git/hanmoto/pending.json` when run again with the same account, input and options. Only a definitive collection refusal on the first create attempt clears the pending operation. A failed retry may follow a committed create, so keep its ID and keys and retry the original command once access is restored.

If plan 34 lands in `hanmoto-client/app/Main.hs` while a milestone is in progress, rebase and re-add the new commands to `parser`, then rerun `just management-test` and `just cli-help-test`. If a prerequisite plan changed a name this plan quotes, follow the code, and record the difference in Surprises & Discoveries and in the MasterPlan's Integration Points.

Complete pending collected publishes before downgrading. An older binary ignores the collection field and could send the wrong draft.


## Interfaces and Dependencies

No library is added. `hanmoto-client/hanmoto-client.cabal` already depends on everything used: `optparse-applicative` for the parser, `mmzk-typeid` for `KindID`, `http-api-data` for `urlPieceOption`, the `relay-pagination` packages for paging, and `hanmoto-api` for the route and shape types. The management test suite in `hanmoto-server/hanmoto-server.cabal` already builds the `hanmoto` executable through `build-tool-depends`.

Prerequisites, as the parent MasterPlan declares them. M1 has none. M2 needs all of [docs/plans/36-create-and-govern-collections-through-the-management-api.md](36-create-and-govern-collections-through-the-management-api.md), and through it the fake authority's collection behavior from [docs/plans/35-inherit-publication-roles-from-an-en-collection-relation.md](35-inherit-publication-roles-from-an-en-collection-relation.md). M3 needs all of [docs/plans/37-place-publications-in-collections-and-list-them-by-collection.md](37-place-publications-in-collections-and-list-them-by-collection.md). [docs/plans/39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md](39-prove-collection-journeys-against-real-providers-and-document-them-for-interface-builders.md) needs this plan's commands for its live journey, and supplies the evidence that closes IR-6.

Each command maps to one operation of the management API. The first three lines exist today, and the rest are fixed by the MasterPlan's wire contract. The collection routes are reached through the new `collections` field of `ServiceApi` (list) and `collectionClient` (everything addressed to one collection). The plan for those routes names the record fields `list`, `create`, `detail`, `rename`, `delete`, `listRoles`, `setRole`, `transfer` and `activity`. Read the final names from `hanmoto-api/src/Hanmoto/Collection/Api.hs` and `hanmoto-api/src/Hanmoto/Api/Publication.hs`.

```text
command                              operationId                    sends                  prints
roles list --publication             listPublicationRoles           role in the path       [RoleAssignment]
roles grant|revoke --publication     setPublicationRole             RoleRequest            MutationResult
(extra read after a refusal)         getPublication                 nothing                nothing
collection create                    createCollection               CollectionDraft        CollectionResult
collection list                      listCollections                relation, q            [CollectionSummary]
collection show                      getCollection                  nothing                CollectionDetail
collection rename                    renameCollection               CollectionDraft        CollectionResult
collection delete                    deleteCollection               nothing                CollectionResult
collection roles list                listCollectionRoles            role in the path       [RoleAssignment]
collection roles grant|revoke        setCollectionRole              RoleRequest            CollectionResult
collection transfer                  transferCollectionOwner        TransferOwnership      CollectionResult
collection activity                  listCollectionActivity         nothing                [CollectionActivityEntry]
collection add                       setPublicationCollection       CollectionMembership   MembershipResult
collection remove                    clearPublicationCollection     nothing                MembershipResult
list --collection                    listPublications               collection             [PublicationSummary]
roles list --publication --inherited listInheritedPublicationRoles  role in the path       [RoleAssignment]
publish --collection                 createPublication              PublicationDraft       PublishResult
```

The shapes the CLI builds are small. `RoleRequest` is `{"principal": "user_…", "role": "Viewer", "present": true}`, `TransferOwnership` is `{"owner": "user_…"}`, `CollectionDraft` is `{"title": "Board reviews", "description": null}`, and `CollectionMembership` is `{"collection": "col_…"}`. The CLI prints replies as the server sent them and decodes only what it must inspect: the `capabilities` of a detail, and the `description` of a collection it is renaming. The problem codes it reacts to are `permission_denied`, on a role change, a membership change or a creating publish, and `collection_unavailable` or `collection_conflict` on a creating publish. It prints every other problem unchanged.

Inside `hanmoto-client/app/Main.hs` this plan adds the following. The names are suggestions, and the behavior is what matters.

```haskell
-- What a role command acts on. M1 adds the first case, M2 the second, M3 the third.
data RoleTarget = OnPublication !Text | OnCollection !Text | InheritedOnPublication !Text

-- Two new ways for a command to fail, beside Local, Remote and RemotePageError.
data Failure
  = …
  | Advised !Problem !Text -- a server refusal plus a "guidance" string; exit 1
  | Usage !Text            -- a refused combination of flags; plain text, exit 2

-- New in PublishOptions, and as the last field of Repository.Intent.
collection :: Maybe Text
```

Other work depends on three things from this plan. The live journey and the documents of plan 39 depend on the command names, flags and output shapes above. Plan 34 depends on nothing here, but shares `parser` and should be given the `guidance` text to extend once `hanmoto members` exists. Future readers of `.git/hanmoto/pending.json` depend on `collection` being an optional key of the saved intent.

Revision 2026-12-25 — Protected uncertain retries, moved token setup ahead of the role checks and kept IR-6 open through the real-provider journey.
