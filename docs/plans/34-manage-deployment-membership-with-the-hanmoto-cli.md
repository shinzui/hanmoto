---
id: 34
slug: manage-deployment-membership-with-the-hanmoto-cli
title: "Manage deployment membership with the Hanmoto CLI"
kind: exec-plan
created_at: 2026-12-23T21:08:36Z
intention: "intention_01majbnc43e4mvjn8ccemqh229"
provenance:
  created_by:
    model: "claude-fable-5-2"
    harness: "claude-code"
    at: 2026-12-23T21:08:36Z
  reviews:
    - model: "claude-fable-5-2"
      harness: "claude-code"
      at: 2026-12-31T01:15:30Z
      verdict: "changes-requested"
      note: "Audited against the tree after collections landed and a scratch En run: MembershipResult name collision, wrong account of En batch-check on an unknown permission, two Milestone 1 commands that fail as written"
  revisions:
    - model: "claude-fable-5-2"
      harness: "claude-code"
      at: 2026-12-31T01:15:30Z
      mode: "update"
      note: "Applied the review: renamed interfaces, made the can_enroll check a precondition, added an old-schema probe, fixed commands, aligned with the delivered collections and role commands"
    - model: "claude-opus-5-6"
      harness: "claude-code"
      at: 2026-12-31T01:42:23Z
      mode: "implement"
      note: "Implemented all four milestones"
---

# Manage deployment membership with the Hanmoto CLI

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A Hanmoto deployment only serves people it knows as members. Today an operator makes someone a
member by writing an authorization record straight into the deployment's En service with `curl`,
which needs a separate En credential, network access to a private service, and knowledge of the
authorization schema. When that step is forgotten, a publication manager who tries to grant the
person a role sees a generic permission error although their own permission is fine.

After this change an authorized operator enrolls people and checks their access with the same
`hanmoto` command and sign-in they already use to publish, against whichever configured deployment
they select:

```bash
hanmoto --server labs members add user_01jz4k8q2pe9vr7w1x0y3t5m6n user_01jz4k9d7gf2a8s4b6c0h1j3kq
hanmoto --server labs members check user_01jz4k8q2pe9vr7w1x0y3t5m6n
```

The first command prints one outcome per person (`enrolled`, `already_member` or `invalid`) and
exits nonzero when any ID was invalid. The second prints whether the person can use Hanmoto and
whether that access is their own membership or comes through a team. The Hanmoto server decides who
may enroll, and writes the membership through the En service it is already configured with, so the
CLI never holds an En credential. This delivers improvement request IR-7,
[docs/improvement-requests/manage-deployment-membership-with-the-hanmoto-cli.md](../improvement-requests/manage-deployment-membership-with-the-hanmoto-cli.md).

Two behaviors change for existing deployments and are deliberate. A person or agent who belongs to
a team linked to the deployment can sign in without an individual membership, which the operator
runbook already promised but the authorization schema did not deliver. And enrollment authority is
its own grant, `enroller`, so an operator can enroll people without also being able to read every
publication.


## Progress

- [x] Milestone 1 (2026-12-30): the schema grants access through linked teams and names enrollment
  authority, and the En adapter reads and writes deployment membership. The En acceptance mode of
  the management suite passed against a scratch En at `ac85e1c`, including the collection scenarios
  on the combined schema, and `en-server check-schema` accepted the edited file.
- [x] Milestone 2 (2026-12-30): `PUT /v1/admin/members` and `GET /v1/admin/members/{member}` enforce
  enrollment authority and report per-person results. `just management-test` and the `hanmoto-api`
  suite passed with the new cases, and `docs/openapi.json` was regenerated.
- [x] Milestone 3 (2026-12-30): `hanmoto members add`, `hanmoto members check` and
  `hanmoto help members` work. The CLI cases in the management suite, the help check and the assist
  check passed.
- [x] Milestone 4 (2026-12-30): `just membership-test` passed all four IR-7 criteria and the
  previous-schema probe on real Shomei and En. The repository publishing and interface journeys
  passed on the combined schema. The operator documentation, ADR 023 and CAP-10 are written, and
  IR-7 is reconciled.


## Surprises & Discoveries

- Linking a team to the deployment did not let that team's people sign in. In
  `config/publication.en` the permission was `can_access = member | team`, and the `team` relation
  holds team objects, so only a check whose subject is the team itself matched. En does not expand
  a concrete object subject into that object's members; its evaluator recurses only through
  userset subjects (`SubjectId _ -> False` in `recursable`, `en-core/src/En/Check.hs` of
  `mori://shinzui/en`). The runbook sentence "That link also lets the team's members use Hanmoto"
  in `docs/user/operate-standalone.md` was therefore true only for a team used as a publication
  owner or role holder. Found while planning on 2026-12-23; it is why Milestone 1 changes the
  schema and proves the new behavior against a real En before anything is built on it.

- The schema edit does what this plan needs. A review on 2026-12-30 ran a scratch En (commit
  `ac85e1c` of `mori://shinzui/en`) first on the unedited `config/publication.en` and then on a
  copy carrying the Milestone 1 edit, with a team link, one team member and one direct member
  stored. `en-server check-schema` accepted the edit over those stored relationships. The same
  `can_access` check that sign-in makes changed for the team member only, and the three-permission
  batch told the two bases apart:

  ```text
  unedited schema   can_access  person:direct-member  allowed
                    can_access  person:reader         denied     (on the linked team)
  edited schema     can_access  person:reader         allowed
                    [can_access, direct_access, team_access]
                      person:direct-member            allowed, allowed, denied
                      person:reader                   allowed, denied,  allowed
                      person:stranger                 denied,  denied,  denied
                    can_enroll  person:enroller       allowed    (can_administer: denied)
  ```

  Writing the same `member` relationship twice returned 200 both times and a relationship query
  filtered to that object, relation and subject returned one edge.

- En's two check routes treat a permission the loaded schema lacks differently. `POST /v1/check`
  answers 400 `unknown_relation`, which Hanmoto turns into a 503. `POST /v1/batch-check` answers
  200 and reports that pair as `denied`, because the batch route fails closed per pair
  (`batchCheckHandler` in `en-servant/src/En/Check/Api.hs` of `mori://shinzui/en`). On the unedited
  schema the review's batch for a direct member came back as:

  ```json
  {"decisions":[{"result":"allowed"},{"result":"denied"},{"result":"denied"}]}
  ```

  So a batch read of the access bases against an En that has not loaded this plan's schema would
  report a member as having access with no basis, silently. The plan now requires the single
  `can_enroll` check to pass before any basis is read (see the Decision Log), and it corrects the
  earlier belief that a `can_enroll` entry in the session route's batch would fail sign-in. Found
  in review on 2026-12-30.

- The collections initiative
  ([MasterPlan 7](../masterplans/7-group-publications-into-collections-that-share-permissions.md),
  plans 35 to 40) was implemented between this plan's drafting and its review. It took the name
  `MembershipResult` for a publication's place in a collection, uses "membership" for that idea
  throughout the server, added fields to `Authority` and a `collection` object to the schema, and
  delivered IR-6, so the CLI already has `hanmoto roles grant`. This plan's interface names, test
  fixture names and Milestone 4 scenario were revised on 2026-12-30 to fit. MasterPlan 7 makes
  whichever initiative lands second responsible for rerunning the shared suites on the combined
  schema, and that is now this plan.


## Decision Log

- Decision: A team linked to the deployment grants its members deployment access. The schema gains
  `team_access = team->member` and `can_access` includes it.
  Rationale: IR-7 AC-2 requires the membership check to report "access through a team" and to agree
  with sign-in, and the operator runbook already documents this behavior. Chosen by the project
  owner over keeping sign-in direct-only. The consequence, stated in the runbook, is that loading
  the new schema admits every person and agent on every team already linked to the policy.
  Date: 2026-12-23

- Decision: Enrollment authority is a new people-only relation `enroller` with
  `can_enroll = enroller | administrator`, checked for both member routes.
  Rationale: Administrators can view and manage every publication. Requiring that authority to add
  a member would force operators to over-grant. Chosen by the project owner over reusing
  `can_administer`. The cost is that the En schema must be loaded before the server that checks
  `can_enroll` is deployed.
  Date: 2026-12-23

- Decision: Enrollment is one idempotent `PUT /v1/admin/members` carrying up to 100 IDs, with no
  `Idempotency-Key` header and no journal row.
  Rationale: Membership is a set. En identifies a relationship by object, relation and subject and
  ignores a repeated write, so a retry cannot create a second assignment and simply reports
  `already_member`. The journal that publication role changes use exists to replay a lost response
  and to keep the ownership projection in step; neither applies here.
  Date: 2026-12-23

- Decision: `members add` always leaves the person with a direct membership, including a person
  who already has access through a team. Only an existing direct membership reports
  `already_member`.
  Rationale: An operator who enrolls a person expects the access to survive the team link being
  removed or the person leaving the team. `members check` shows both bases.
  Date: 2026-12-23

- Decision: Scope is enrolling and checking people. Removing a member, enrolling agents or teams,
  and granting `creator`, `enroller` or `administrator` stay En operations, documented in the
  runbook.
  Rationale: IR-7 asks for add and check of people identified by Shomei `user_…` IDs. Each of the
  others carries its own authority question and is a separate request.
  Date: 2026-12-23

- Decision: `GET /v1/session` keeps its current capability list and does not report enrollment
  authority.
  Rationale: IR-7 asks for operator commands, and nothing in this plan reads such a capability.
  The rationale recorded on 2026-12-23, that a `can_enroll` check would make sign-in answer 503 on
  a deployment whose En still has the old schema, was wrong: the session route asks through
  `POST /v1/batch-check`, which reports an unknown permission as `denied` (see Surprises &
  Discoveries). Adding an `enroll_members` capability later is therefore safe on any schema and is
  a small separate change if an interface needs it.
  Date: 2026-12-23, rationale corrected 2026-12-30

- Decision: Both member routes first require `can_enroll` through one `POST /v1/check`, and read
  access bases only after it has passed.
  Rationale: That check is the only request in these routes that fails when En has not loaded this
  plan's schema. The batch that reads the bases would instead answer with denials and produce a
  wrong report or a needless write. Keeping the single check first is what makes an old schema
  show up as a retryable 503 on these two routes and nowhere else. It must not be folded into the
  batch.
  Date: 2026-12-30

- Decision: The interface names say "enrollment" and "member access" and avoid the bare word
  "membership": `EnrollmentRequest`, `EnrollmentResult` and `MemberAccessView` in the API,
  `MemberAccess` and `readMemberAccess` in `Authority`, operation ID `getMemberAccess`.
  Rationale: `MembershipResult` already names the result of placing a publication in a collection
  in `hanmoto-api/src/Hanmoto/Api/Publication.hs`. The OpenAPI document keys schemas by type name,
  so a second type of that name would replace the first, and the server already uses "membership"
  for collections. The wire shapes and the CLI commands are unchanged.
  Date: 2026-12-30

- Decision: The membership check requires enrollment authority, not mere membership.
  Rationale: IR-7 describes it as an operator tool, and it answers for arbitrary people.
  Date: 2026-12-23

- Decision: The server validates only the form of an ID. It does not confirm that Shomei has such
  an account.
  Rationale: Hanmoto holds a token introspection credential for Shomei and no directory read. An
  enrolled ID grants nothing until an account with exactly that ID signs in, and a service
  account's backing user enrolled by mistake gains nothing because agents authenticate as `agent`
  objects, not `person` objects. The runbook tells operators how to verify an ID first.
  Date: 2026-12-23


## Outcomes & Retrospective

Completed 2026-12-30. An operator with `enroller` or `administrator` enrolls people and checks their
access with `hanmoto members add` and `hanmoto members check`, and the CLI holds no En key. All four
IR-7 criteria passed on two standalone deployments in `tests/acceptance/membership.py`, which runs in
about 16 seconds. On an En with the previous schema, sign-in worked and both commands answered 503
without writing anything.

The interfaces were built as planned. The acceptance script also confirms that a person who is not
enrolled can read their own ID from Shomei's `GET /oauth/userinfo`, because the runbook depends on it.

Proving the `team->member` arrow against a real En first, and correcting the batch-check assumption in
review, meant that no route or command had to be reworked. The durable rule from that review, that a
route depending on a new permission must first pass a single check for it, is in
[ADR 023](../adr/023-enroll-deployment-members-through-the-management-service.md).

Friction: FRIC-32 in `docs/friction-log/` remains `logged`. The first run of the interface journey
timed out while the dev shell's `hurl-workbench` wrapper compiled the tool. Building it beforehand
fixed the run, but the recipe can still time out on a machine that has not built the tool.

Not done here: the Labs rollout, which follows the order in the operator runbook.


## Context and Orientation

Hanmoto publishes versioned HTML. A *deployment* is one running Hanmoto with its own database,
identity provider and authorization data; the project owner's is called Labs. This plan concerns
the *standalone* deployment shape, the only one the server binary implements, in which two other
services sit beside Hanmoto.

*Shomei* is the identity provider. A person signs in there and receives an access token; Shomei
identifies each account by an ID of the form `user_` followed by 26 lowercase characters. Hanmoto
verifies a token by asking Shomei to introspect it
(`hanmoto-server/src/Hanmoto/Server/Shomei.hs`).

*En* is the authorization service (`mori://shinzui/en`). It stores *relationships*, each a triple
of an object, a relation and a subject, such as "object `publication_policy:hanmoto`, relation
`member`, subject `person:user_…`". A *schema* file tells En which relations exist and how
*permissions* are computed from them. Hanmoto's schema is `config/publication.en`. Hanmoto calls
En over HTTP with a read-write key (`HANMOTO_EN_URL`, `HANMOTO_EN_KEY`): `POST /v1/check` asks
whether a subject holds a permission on an object, `POST /v1/batch-check` asks several such
questions against one snapshot, and `POST /v1/relationships` writes relationships. A repeated write
of an existing relationship is a no-op. An En call that does not return HTTP 200 reaches Hanmoto as
`AuthorityUnavailable` (`hanmoto-server/src/Hanmoto/Server/ProviderHttp.hs`) and leaves the API as
a retryable 503 with code `authorization_unavailable`. That covers a `/v1/check` that names a
permission the loaded schema lacks (En answers 400 `unknown_relation`) and a write of a relation
the schema lacks (400 `schema_violation`). It does not cover `/v1/batch-check`: there En answers
200 and reports a pair it cannot evaluate as `denied`. A batch holds at most `EN_MAX_BATCH_SIZE`
pairs, 1000 unless the En deployment lowers it.

Every deployment has exactly one *publication policy* object, `publication_policy:hanmoto`. It
carries the deployment-wide grants. The schema file also defines `publication`, `collection`,
`agent`, `share_link` and `project` objects, which this plan leaves untouched. Before this plan
the part it changes reads:

```text
object team {
  relation member: person, agent
  relation administrator_member: person
}

object publication_policy {
  relation member: person, agent
  relation team: team
  relation creator: person, agent, team#member
  relation administrator: person, team#administrator_member
  relation indexer: person, agent
  relation event_reader: person, agent
  permission can_access = member | team
  permission can_create = creator
  permission can_administer = administrator
  permission can_index = indexer
  permission can_read_events = event_reader
}
```

A *member* is a person or agent with the `member` relation; this plan calls that a *direct
membership*. *Deployment access* is the permission `can_access`. Hanmoto requires it at two
moments, both in `bindStandaloneEn` in `hanmoto-server/src/Hanmoto/Server/En.hs`: `authenticate`
calls the local `requireMember` for every caller on every request, so a non-member's sign-in fails
with 403 `permission_denied`; and `resolveSubject` calls it for the recipient when a publication
manager grants a role (`configureRole` in `hanmoto-server/src/Hanmoto/Server/Management.hs`), which
is where the misleading permission error in IR-7 comes from. The collection role routes in
`hanmoto-server/src/Hanmoto/Collection/Handler.hs` call `resolveSubject` the same way. A
*team link* is the relationship `publication_policy:hanmoto#team@team:<id>`; see Surprises &
Discoveries for what it did and did not grant. Hanmoto's API and CLI name a team `team:NAME`, and
that whole string is the ID of the En object of type `team`, so the acceptance scripts seed the
object as `en_object("team", "team:reviewers")`. Membership grants nothing else: creating a
publication needs `creator`, administering needs `administrator`, and opening a publication needs
a role on that publication or on its collection.

Two meanings of "membership" now exist in this repository. This plan is about *deployment
membership*, defined above. The collections work uses "membership" for a publication's place in a
*collection*, a named group of publications that share roles: `CollectionMembership` and
`MembershipResult` in `hanmoto-api/src/Hanmoto/Api/Publication.hs`, `changeMembership` and
`recoverMembershipIntents` in `Management.hs`, and the `memberships` reference in the management
test fixture. Nothing this plan adds may reuse those names, and its interface names are chosen
accordingly (see the Decision Log).

The server reaches En only through the `Authority` record in
`hanmoto-server/src/Hanmoto/Server/Authority.hs`, a record of functions such as `check`,
`checkMany`, `changeRelations` and `readAdministrators`, plus the `Permission` and `Resource`
types (`DeploymentPolicy` is the resource for the policy object). `bindEn` in
`hanmoto-server/src/Hanmoto/Server/En.hs` fills in the En-backed functions; `permissionName` there
maps each `Permission` to its En name with a case for every constructor. Tests substitute their
own `Authority`: the management suite builds a complete record in
`hanmoto-server/test/ManagementTest.hs`, whose `granted` helper also has a case for every
`Permission`, and other suites override fields of `unavailableAuthority`.

The HTTP API is declared as Servant route records in the `hanmoto-api` package and implemented in
`hanmoto-server`. Deployment-wide routes live under `/v1/admin` in
`hanmoto-api/src/Hanmoto/Administration/Api.hs` (`AdministrationRoutes`) with handlers in
`hanmoto-server/src/Hanmoto/Administration/Handler.hs`. A handler wraps its work in `route` or
`routePage` from `Management.hs`, which authenticate the caller, and calls
`authorize environment True caller <permission> <resource>` for a fresh En check, which is one
`POST /v1/check`. `authorize` turns a denial into 403 `permission_denied` with the fixed detail
"The caller has no permission for this operation"; a handler that wants its own detail calls
`Auth.requirePermission` itself and raises `failed Problems.permissionDenied "<detail>"`, both of
which are exported. Failures are RFC 9457 problem documents whose codes come from the catalog in
`hanmoto-api/src/Hanmoto/Api/Result.hs`. `docs/openapi.json` is generated from the route types
(`just openapi`); `hanmoto-api/src/Hanmoto/Api/OpenApi.hs` lists an operation ID per route, and
`hanmoto-api/test/OpenApiTest.hs` lists the served paths and validates an example of each response
type against its generated schema. The session route in
`hanmoto-server/src/Hanmoto/Session/Handler.hs` reports deployment capabilities from one
`checkMany` call.

The CLI is the `hanmoto` executable in `hanmoto-client/app`. `Main.hs` holds the `Command` type,
the option parser and `execute`, which calls the API through the Servant client
`Hanmoto.Client.serviceClient` and prints JSON on standard output; a failure prints a JSON problem
on standard error and exits 1. `call` retries a retryable problem twice. For some refusals the CLI
adds a `guidance` field to the printed problem (`adviseDenied` and the `Advised` failure); the one
that matters here is `roleAdvice`, which answers a refused `roles grant` with "A person or agent
must already be a member of this deployment. Ask the operator to check enrollment, then retry."
A *server profile* is a
named entry in the user's `~/.config/hanmoto/config.yaml` selected with `--server NAME`
(`hanmoto-client/app/CliConfig.hs`); the caller authenticates with a personal browser sign-in or
with `--token-file`. Offline help topics are Markdown files in `hanmoto-client/help`, registered in
`hanmoto-client/app/Help.hs`; `tests/acceptance/cli-help.py` requires the registry and the
directory to match.

Three kinds of test matter here. `just management-test` runs
`cabal test hanmoto-server:hanmoto-server-management`, which exercises the routes with the fixture
`Authority` and then runs the real CLI binary against that server
(`hanmoto-server/test/CliAcceptance.hs`). The same command with `HANMOTO_TEST_EN_URL` and
`HANMOTO_TEST_EN_KEY` set instead runs `exerciseEn` in `hanmoto-server/test/EnAcceptance.hs`, which
drives `bindEn` against a real En and ends with the collection scenarios. Adding
`HANMOTO_TEST_EN_PREVIOUS_SCHEMA=1` selects `exercisePreviousSchema`, which expects an En loaded
with the schema from before collections existed; this plan does not change it and does not need to
run it. The Python scripts in `tests/acceptance` start complete disposable deployments with real
Shomei, En and PostgreSQL through `start_stack` in `tests/acceptance/standalone_stack.py`, whose
`schema_path` argument loads a different schema file into that stack's En.
`tests/acceptance/repository-publish.py` already starts two stacks and runs the CLI against both
with a profile file and token files, and `check_schema_order` in
`tests/acceptance/interface-workflows.py` shows how to probe a server against an En that still has
an older schema.

Relevant architecture decisions, all in `docs/adr/`, which is a plain directory of numbered
Markdown files and not a profiled bundle:

- [ADR 005](../adr/005-gate-management-on-publication-authority.md) requires a verified caller and
  an En decision for every management action, keeps the read-write En credential with the
  management workload only, and separates creation authority on the policy from roles on a
  publication. This plan keeps all three: the CLI never receives the En key.
- [ADR 010](../adr/010-administer-publications-through-an-inherited-en-policy-relation.md) grants
  administrator authority through the `administrator` relation on the policy and keeps `direct_*`
  permissions as a separate basis for a decision. The new `direct_access` and `team_access`
  permissions follow that pattern.
- [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md)
  fixes one problem catalog and derives OpenAPI from the route types with stable operation IDs.
- [ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) binds CLI credentials to the
  selected deployment, which is what makes "enroll on this deployment only" hold.
- [ADR 020](../adr/020-keep-cli-discovery-and-assist-outside-management.md) embeds the help guides
  and reuses their registry for the assistant context.
- [ADR 022](../adr/022-share-roles-across-publications-through-an-en-collection-relation.md) added
  the `collection` object to the same schema file and set the rule this plan repeats: load the
  schema into En before deploying the server that depends on it.

Improvement request IR-6, `docs/improvement-requests/manage-publication-roles-with-the-cli.md`,
was completed by plan 38 on 2026-12-25: `hanmoto roles grant`, `roles list` and `roles revoke`
exist, and Milestone 4 uses them. Plan 38 left one thing for this plan: its refusal guidance tells
the manager to ask an operator about enrollment, and should name `hanmoto members check` once that
command exists.

[MasterPlan 7](../masterplans/7-group-publications-into-collections-that-share-permissions.md)
coordinated the collections work and is not this plan's parent. Its dependency notes say that
whichever of the two efforts integrates second reruns the En acceptance scenarios on the combined
schema, the management suite, the OpenAPI checks and the CLI help and assist tests. Collections
landed first, so those reruns are this plan's supporting checks.


## Plan of Work

### Milestone 1: schema and En adapter

This milestone changes who En says has access and gives the server typed functions to read and
write membership. It comes first because the team behavior is the one claim in this plan that
rests on another project's evaluator, so it is proved against a real En before routes and commands
are built on it.

Edit the `publication_policy` object in `config/publication.en` to this:

```text
object publication_policy {
  relation member: person, agent
  relation team: team
  relation creator: person, agent, team#member
  relation administrator: person, team#administrator_member
  relation enroller: person
  relation indexer: person, agent
  relation event_reader: person, agent
  permission direct_access = member
  permission team_access = team->member
  permission can_access = direct_access | team | team_access
  permission can_create = creator
  permission can_administer = administrator
  permission can_enroll = enroller | administrator
  permission can_index = indexer
  permission can_read_events = event_reader
}
```

`team->member` is En's arrow: follow each `team` relationship to its team object and evaluate
`member` there. The bare `team` term stays, because `requireMember` checks a team object itself
when a team is a publication owner or role holder. The change only adds relations and widens
permissions, so no stored relationship becomes invalid.

In `hanmoto-server/src/Hanmoto/Server/Authority.hs` add the `Enroll` constructor to `Permission`
(it applies to `DeploymentPolicy`), a `MemberAccess` record with the three booleans `access`,
`direct` and `viaTeam`, and two fields on `Authority`: `readMemberAccess`, which takes subjects and
returns one `MemberAccess` each in the same order, and `enrollMembers`, which takes subjects and
ensures each has a direct membership. Give both an unavailable default in `unavailableAuthority`.
In `hanmoto-server/src/Hanmoto/Server/En.hs` map `Enroll` to `can_enroll` and implement the two
fields in `bindEn`: `readMemberAccess` is one fully consistent `/v1/batch-check` with the pairs
`can_access`, `direct_access` and `team_access` on `publication_policy:hanmoto` for each subject,
so the three answers for a person come from one snapshot; `enrollMembers` is one
`/v1/relationships` write of a `member` relationship per subject. Given an empty list, neither
calls En. Leave `requireMember` as it is: it already checks `can_access`, which is what
makes the check agree with sign-in. `readMemberAccess` cannot tell an En on an older schema from a
person without a direct membership, because the batch route reports the unknown permissions as
denials; say so in the field's comment, and note that callers must have passed an `Enroll` check
first.

Extend `hanmoto-server/test/EnAcceptance.hs` with a function `exerciseMemberAccess`, called from
`exerciseEn` before `exerciseCollections`, in the way `exerciseCollections` and `exerciseWrites`
are separate functions. Add to the main seed a team link from the policy to the En object
`ref "team" "readers"` (whose `member` relationships for `person:reader` and `agent:operator` are
already seeded), a direct `member` for a new `person:direct-member`, and `enroller` for a new
`person:enroller`. The seed is one write, so against an En that lacks the `enroller` relation it
fails as a whole and the suite stops at its first status assertion. Assert, in this order so that
a wrong assumption about the arrow fails first: `readMemberAccess` for `direct-member`, `reader`
and `owner` returns access with a direct basis, access with a team basis, and no access; a raw
`/v1/check` of `can_access` for `person:reader` is allowed, which is the exact request sign-in
makes; `check` of `Enroll` on `DeploymentPolicy` succeeds for the enroller, the administrator and
the team administrator and is `Denied` for `owner` and for `reader`, who by that point in
`exerciseEn` owns the suite's publication; the enroller is `Denied` `Administer` on the policy and
`View` on a publication; `enrollMembers` for a new `person:newcomer` run twice succeeds
both times, after which `readMemberAccess` reports a direct basis and a `/v1/relationships/query`
whose filter gives `objectType`, `objectId`, `relation`, `subjectType` and `subjectId` returns
exactly one edge; and `newcomer` is still `Denied` `Create` and `Administer` on the policy and
`View` on a publication. The publication in these assertions can be any fresh `pub` identifier,
since none of these people holds a role anywhere.

Adding a `Permission` constructor and `Authority` fields breaks `permissionName` in `En.hs` and, in
`hanmoto-server/test/ManagementTest.hs`, the `granted` helper and the complete `Authority` record;
give that fixture placeholder implementations now and real ones in Milestone 2. Search the other
test suites for `Auth.Authority {` and for case expressions over `Permission` before building. The
milestone is done when the commands under "Milestone 1" in Concrete Steps pass. That run also
executes the collection scenarios on the combined schema, which is the rerun MasterPlan 7 asks of
whichever effort lands second.

### Milestone 2: management routes

This milestone exposes membership through the API. At the end a caller with enrollment authority
can enroll a batch and check one person over HTTP, and everyone else is refused.

In `hanmoto-api/src/Hanmoto/Administration/Api.hs` add two routes to `AdministrationRoutes`, both
under the existing `/v1/admin` prefix and both taking the usual `Credentials` headers.
`PUT /v1/admin/members` takes the JSON body `{"subjects": ["user_…", …]}` and answers
`{"results": [{"subject": "…", "outcome": "enrolled"}, …]}`, where `outcome` is one of `enrolled`,
`already_member` and `invalid`. `GET /v1/admin/members/{member}` answers
`{"subject": "…", "access": true, "direct": false, "viaTeam": true}`. Declare the types
`EnrollmentRequest`, `EnrollmentResult` with its `EnrollmentEntry` and `EnrollmentOutcome`, and
`MemberAccessView`, with JSON and OpenAPI schema instances as the neighboring types do; the
outcome needs hand-written instances for its three lowercase words, in the way `SubjectKind` in
`hanmoto-api/src/Hanmoto/Api/Publication/Access.hs` spells its values. Do not name anything
`Membership…` (see the Decision Log). Add
a problem `member` (400, title "Invalid request", not retryable) to
`hanmoto-api/src/Hanmoto/Api/Result.hs` and its catalog, and the operation IDs `enrollMembers` and
`getMemberAccess` to `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`. In
`hanmoto-api/test/OpenApiTest.hs` add both paths to `servedPaths`, which is kept sorted, and a
`validate` line for each of the three top-level types, including an `EnrollmentResult` that
carries all three outcomes. Regenerate `docs/openapi.json` with `just openapi`.

Implement both in `hanmoto-server/src/Hanmoto/Administration/Handler.hs`, which so far uses only
`routePage`; import `route` and `failed` from `Hanmoto.Server.Management`, and the problem catalog
as `Hanmoto.Api.Result qualified as Problems` like `Hanmoto/Collection/Handler.hs`. Each route
authenticates through `route`, then requires `Enroll` on
`DeploymentPolicy` with a fresh single check, and does nothing else until that check has passed.
This order is not a matter of style: on an En that has not loaded the Milestone 1 schema it is the
only request that fails, and it is what turns that situation into a 503 instead of a wrong answer
(see the Decision Log). A caller without the authority receives 403 `permission_denied` whose
detail says that enrolling and checking members needs the `enroller` or `administrator` relation
on the deployment, so the failure is actionable for any API client. To attach that detail, call
`Auth.requirePermission environment.authority True caller Auth.Enroll Auth.DeploymentPolicy`
directly, raise `failed Problems.permissionDenied "<that sentence>"` on `Left Auth.Denied`, and
pass every other result through `provider`.

The enrollment handler rejects an empty list or more than 100 entries with the `member` problem.
It treats an entry as valid when it parses as a Shomei user ID, that is a TypeID with prefix `user`
(`KindID.parseText @"user"`, as `parseSubject` in `En.hs` does); `agent:…`, `team:…` and anything
else is `invalid`. It collapses repeated IDs to their first occurrence, reads the access of the
valid people with `readMemberAccess`, writes a direct membership for those who lack one in a single
`enrollMembers` call, and answers one result per distinct entry in first-seen order: `enrolled`
when it wrote, `already_member` when a direct membership existed, `invalid` otherwise. Invalid
entries do not stop the valid ones, and a batch with no valid entry writes nothing. An En failure
fails the whole request with the existing retryable 503 and no partial result, which is safe
because the next attempt finds whatever was written. After a successful write, emit one line on
standard error naming the verified caller and the newly enrolled IDs, since no deployment-level
activity log exists to hold it. The limit of 100 keeps the read at 300 pairs, inside En's default
batch limit of 1000.

The check handler rejects a malformed ID with the `member` problem and otherwise returns the three
booleans from `readMemberAccess`.

In `hanmoto-server/test/ManagementTest.hs` back the fixture's two new fields with one `IORef` set
of direct members and one of team members, named so they cannot be mistaken for the existing
`memberships` reference, which maps publications to collections. Add `Auth.Enroll -> []` to
`granted`, and allow `Enroll` on `DeploymentPolicy` for the fixture's `administrator` identity only
in both `check` and `checkMany`. Make the two new fields honor the fixture's `outage` switch. Add
cases through the Servant client: the publication owner and an ordinary member are refused 403 on
both routes, and the detail names `enroller`; the administrator enrolls a batch of one new valid
ID, one already-direct ID, one ID seeded with team access only, and one malformed string, and
receives `enrolled`, `already_member`, `enrolled`, `invalid`; repeating the valid IDs returns
`already_member` for each and the set holds each once; an empty list and a list of 101 are refused
with `member`; the check reports a direct member, a team-only member before enrollment, and an
unknown person correctly; and with the outage switch on, both routes answer 503
`authorization_unavailable`. Generate valid IDs with `KindID.genKindID @"user"`. The fixture cannot
show the old-schema behavior, because it is not En; Milestone 4 proves that against a real one.

### Milestone 3: CLI commands and help

This milestone gives operators the commands. At the end `hanmoto members add` and
`hanmoto members check` work against any selected server with the existing credentials.

In `hanmoto-client/app/Main.hs` add `MembersAdd` (one or more IDs) and `MembersCheck` (one ID) to
`Command`, and a `members` management command with `add USER_ID…` and `check USER_ID`
subcommands next to `share`. `members add` refuses more than 100 IDs locally with a clear message,
calls the enrollment route once, prints the response JSON on standard output, and exits 1 when any
outcome is `invalid`, the same shape `publish` uses for a failed association. `members check`
calls the check route and prints the response; it exits 0 whenever the check itself succeeded, also
when `access` is `false`, so that it reports instead of judging. Route problems flow through the
existing `call` and `die`, so an unauthorized caller sees the server's 403 problem on standard
error and exit 1, and a transient 503 is retried twice before failing. The server's detail already
says which grant is missing, so these two commands add no `guidance` of their own.

Finish what plan 38 left for this plan. In `roleAdvice` in the same file, replace "Ask the operator
to check enrollment, then retry." with a sentence that names the command, such as "An operator can
check with hanmoto members check and enroll with hanmoto members add." Keep the words "member of
this deployment" in that message, because two existing assertions in
`hanmoto-server/test/CliAcceptance.hs` and the journey in `tests/acceptance/interface-workflows.py`
look for them.

Add `hanmoto-client/help/members.md` and register it in `hanmoto-client/app/Help.hs` as topic
`members`. It explains, in the style of `help/share.md`: what membership grants and does not grant;
that the caller needs `enroller` or `administrator` on that deployment; how to verify an ID before
enrolling it; both commands with `--server`; how to read each outcome and the three check fields;
that rerunning `add` is the recovery for a failed or interrupted enrollment; and that a 503 that
persists on these commands only means the deployment's En has not loaded the current schema. The
guides are plain text that the CLI rewraps: a heading is a line in capitals, and a command line is
indented by two spaces. Point the "SHARE WITH MEMBERS" paragraph of
`hanmoto-client/help/share.md` at the new topic, and in `hanmoto-client/help/collections.md` change
"Ask an operator to check whether the recipient belongs to this deployment. Only operators can
enroll them." so that it names `hanmoto help members`.

Extend `hanmoto-server/test/CliAcceptance.hs`, which runs the built binary against the fixture
server. Write a token file containing `administrator`, which the fixture authority accepts as the
bearer token of its administrator, and generate the new person's ID with
`KindID.genKindID @"user"`. With the administrator token file, `members add <new> not-a-user`
exits 1 with `enrolled` and `invalid` on standard output; `members add <new>` then exits 0 with
`already_member`; and `members check <new>` reports `access` and `direct` true. With the member
token file, the existing `refused` helper covers the denial: `members add <new>` exits 1 with empty
standard output and a `permission_denied` problem on standard error, and the helper's hint
argument is `""` because no guidance is attached.

### Milestone 4: acceptance on two deployments, and documentation

This milestone proves the IR's four criteria end to end and makes the workflow discoverable.

Write `tests/acceptance/membership.py` on the model of `tests/acceptance/repository-publish.py`:
start two stacks `a` and `b` with `start_stack`, write a profile file naming both, and invoke
`HANMOTO_CLI` with `--config`, `--server` and `--token-file`. Run the CLI with the script's own
`subprocess.run`, not with `run` from `standalone_stack.py`, because that helper raises on a
nonzero exit and discards standard error, and this scenario asserts on both. Remove
`HANMOTO_SERVER`, `HANMOTO_ENDPOINT`, `HANMOTO_TOKEN` and `HANMOTO_TOKEN_FILE` from the CLI's
environment as `repository-publish.py` does, because the recipe exports `HANMOTO_SERVER` as a
binary path while the CLI reads it as a profile name, and assert that neither stack's En key
appears anywhere in that environment. Seed through En only what an operator bootstraps by hand: on
each stack an operator with `member` and `enroller`; on `a` an owner with `member` and `creator`
who publishes one page with the CLI, and a team linked to the policy with one person as its
`member`. Seed the team as the other scripts do, as the En object `en_object("team",
"team:readers")`, so that it is the same object Hanmoto would address as the principal
`team:readers`. Everyone else starts with a Shomei account and no relationship. "Can sign in" is
`GET /v1/session` with the person's token answering 200, and "cannot" is 403. Add a
`membership-test` recipe to `justfile` that builds and exports the four Hanmoto binaries exactly
as `repository-publish-test` does and runs the script. The scenario, which Validation and
Acceptance maps to the criteria, ends by printing `deployment membership acceptance: ok`.

The same script proves the rollout claim the runbook is about to make. Start a third stack with
`start_stack(…, schema_path=<file>)`, where the file is `config/publication.en` with this plan's
edit undone: drop the `enroller`, `direct_access`, `team_access` and `can_enroll` lines and restore
`permission can_access = member | team`, then assert that the result contains none of those four
names. `check_schema_order` in `tests/acceptance/interface-workflows.py` builds an older schema the
same way. On that stack seed one person with `member` and `administrator`. That person's
`GET /v1/session` answers 200 and lists `administer`, while `members check` and `members add` for
any valid ID each exit 1 with a 503 `authorization_unavailable` problem on standard error, and a
relationship query shows that nothing was written.

Update the documentation. In `docs/user/operate-standalone.md`: make "Prepare identity and storage"
describe the one-time bootstrap of the first operator in En (`member` plus `enroller` or
`administrator`) and say that further people are enrolled with the CLI; add a section "Manage
deployment members" covering how to verify a person's Shomei ID before enrolling it, the two
commands, how to interpret outcomes and check results,
recovery by rerunning, removing a mistaken membership with an En `deletes` write, and granting
`enroller` with the exact relationship JSON in the style of the "Deployment administrators"
section; add a rollout section in the style of the existing "Roll out the collection schema"
section that states the order (review existing team links, run En's schema check, load the schema,
deploy the server, grant `enroller`), that loading the schema admits everyone on already linked
teams, that an En still on the old schema makes only the member routes answer 503, and that the
member routes send En up to 300 pairs in one batch, so `EN_MAX_BATCH_SIZE` must stay at 300 or
more. Three existing passages tell the operator to provision people in En and now need the CLI
instead: the "Set `member` on `publication_policy:hanmoto`" sentence of "Prepare identity and
storage", the "Provision team members on `publication_policy:hanmoto`" sentence of "Set up
personal CLI publishing", and, in the Meibo section, the sentence that a person owner "must
already be a member". Agents are still enrolled in En, so leave the sentences about an agent's
`member` relationship. The Meibo section's sentence "That link also lets the team's members use
Hanmoto" becomes true with this schema; keep it and say which schema it needs. Mention the routes
in the Management section of `docs/user/publication-api.md`, replace the membership sentence in
the "Standalone management" section of `README.md`, and add a capability record to
`docs/capabilities` modeled on `docs/capabilities/administer-publications.md`. Both documentation
directories are profiled OKF bundles: allocate identifiers with `okf id next`, advance each edited
document's `timestamp`, add a log entry with `okf log add`, and keep `just docs-check` passing.

For the ID verification text, document only what Shomei offers. An account's ID is the `sub` claim
of its tokens. `shomei-admin users` has `create` and `reset-mfa` and no command that looks an
account up, and `mori registry docs shinzui/shomei` lists nothing, so read `docs/user/oidc.md` and
`docs/user/api.md` in the Shomei checkout that `mori registry show shinzui/shomei --full` reports.
Shomei serves the OpenID Connect route `GET /oauth/userinfo`, which returns `sub` for the token
presented, so a person who cannot yet sign in to Hanmoto can read their own ID there and send it
to the operator. Cite Shomei documents by `mori://shinzui/shomei/…` URI, as the runbook already
does. If the documented procedure turns out to need something Shomei lacks, record that as a
finding in this plan and do not invent a command.

Record the durable decisions as a new ADR in `docs/adr/`, numbered after the highest existing file
(022 at the time of this review) and written in the corpus's plain style (title line, status line,
Context, Decision, Consequences): deployment membership is enrolled through the management service
under a dedicated `can_enroll` permission; team links grant access through `team->member`; and a
route that depends on a permission newer than a deployment's schema must first pass a single
`/v1/check` for it, because En's batch check reports an unknown permission as a denial. Add one
line to ADR 005's Consequences pointing at it, as ADR 010 did. Finally reconcile IR-7 the way IR-6
was reconciled: set `status: completed`, `completedAt`, a `resolution` naming the evidence and
`targetPlan: mori://shinzui/hanmoto/plans/34-manage-deployment-membership-with-the-hanmoto-cli`,
advance its `timestamp`, and add a log entry to `docs/improvement-requests/log.md`.

A rollout to Labs is not part of this plan's acceptance. When it happens it follows the rollout
order in the runbook and is recorded under `docs/acceptance/` like earlier rollouts.


## Concrete Steps

Work from the repository root `/Users/shinzui/Keikaku/bokuno/hanmoto` in the project's development
shell (`direnv` loads it; otherwise `nix develop`). Stage explicit paths when committing, because
other sessions commit in this repository concurrently, and end every commit message with these
trailers:

```text
ExecPlan: docs/plans/34-manage-deployment-membership-with-the-hanmoto-cli.md
Intention: intention_01majbnc43e4mvjn8ccemqh229
```

Milestone 1 needs En's binaries. Build them once from the En checkout that
`mori registry show shinzui/en --full` reports, and note the commit in Surprises & Discoveries if
it differs from `ac85e1c`, the commit the review probed. The `exe:` prefix is required: the
`en-server` package has two executables, and `cabal list-bin en-server` refuses to choose.

```bash
cd /Users/shinzui/Keikaku/bokuno/en
git rev-parse --short HEAD
cabal build exe:en-server exe:en-migrate
export EN_SERVER="$(cabal list-bin exe:en-server)" EN_MIGRATE="$(cabal list-bin exe:en-migrate)"
```

Then, from the Hanmoto root, start a scratch PostgreSQL and En with the edited schema, run the En
acceptance mode, and stop what was started by its saved process ID. `en-server check-schema PATH`
reports which stored relationships a candidate schema would strand and exits 0 when it strands
none; it prints a warning about a built-in demo schema when `EN_SCHEMA_PATH` is unset, which does
not affect the result. On the empty scratch database it only proves that the file parses; its
real use is against a deployment's En database before that deployment loads the schema, with
`--tenant NAME` when that En hosts several tenants. En refuses to start with an API key shorter
than 16 bytes, so the scratch key below is longer.

```bash
cd /Users/shinzui/Keikaku/bokuno/hanmoto
scratch="$(mktemp -d)"
key=scratch-key-0123456789abcdef
initdb -D "$scratch/pg" -U hanmoto_test -A trust --no-locale -E UTF8
pg_ctl -D "$scratch/pg" -l "$scratch/postgres.log" -o "-c listen_addresses='' -k '$scratch'" -w start
createdb -h "$scratch" -U hanmoto_test en
export EN_DB="host=$scratch user=hanmoto_test dbname=en"
DATABASE_URL="$EN_DB" "$EN_MIGRATE" up
EN_DATABASE_URL="$EN_DB" "$EN_SERVER" check-schema "$PWD/config/publication.en"
EN_DATABASE_URL="$EN_DB" EN_PORT=18181 EN_SCHEMA_PATH="$PWD/config/publication.en" \
  EN_API_KEYS_READ_WRITE="hanmoto:$key" "$EN_SERVER" > "$scratch/en.log" 2>&1 &
echo $! > "$scratch/en.pid"
sleep 3 && kill -0 "$(cat "$scratch/en.pid")" || cat "$scratch/en.log"
HANMOTO_TEST_EN_URL=http://127.0.0.1:18181 HANMOTO_TEST_EN_KEY="$key" just management-test
kill "$(cat "$scratch/en.pid")"
pg_ctl -D "$scratch/pg" -m fast -w stop
```

```text
standalone authority against En: OK
```

`EnAcceptance.hs` seeds fixed names, so use a fresh scratch database for each run. If `mktemp -d`
returns a long path, PostgreSQL may reject the socket directory; use a short directory under
`/tmp` instead.

The evidence that the edit is what grants team access is a direct before-and-after check, and it
was recorded during review (see Surprises & Discoveries). To repeat it, start the scratch En with
`EN_SCHEMA_PATH` pointing at a copy of the schema from before the edit
(`git show HEAD:config/publication.en > "$scratch/before.en"` while the edit is uncommitted),
write a team link and a team member, and ask the question sign-in asks. The answer is `denied`
before the edit and `allowed` after it. Running the extended `EnAcceptance.hs` against the old
schema is not that evidence: its seed writes an `enroller` relationship, which the old schema
refuses, so the suite stops at the seed.

```bash
policy='{"objectType":"publication_policy","objectId":"hanmoto"}'
team='{"objectType":"team","objectId":"readers"}'
reader='{"kind":"id","objectType":"person","objectId":"reader"}'
en() { curl -s -H "Authorization: Bearer $key" -H "Content-Type: application/json" -d "$2" "http://127.0.0.1:18181$1"; }
en /v1/relationships "{\"tuples\":[{\"object\":$policy,\"relation\":\"team\",\"subject\":{\"kind\":\"id\",\"objectType\":\"team\",\"objectId\":\"readers\"}},{\"object\":$team,\"relation\":\"member\",\"subject\":$reader}]}"
en /v1/check "{\"consistency\":{\"mode\":\"fullyConsistent\"},\"context\":{\"values\":{}},\"subject\":$reader,\"permission\":\"can_access\",\"object\":$policy}"
```

```json
{"decision":{"result":"denied"},"checkedAt":"en1.…","grantGeneration":"gg1_1"}
```

Milestones 2 and 3 run without external services.

```bash
just build
just management-test
cabal test hanmoto-api
just openapi
just openapi-check
just cli-help-test
just cli-assist-test
```

`just management-test` ends with the suite's single case reported `OK`, `just openapi-check`
prints nothing, and `git diff --stat docs/openapi.json` shows the two new paths and their schemas.
A manual look at the command surface:

```bash
"$(cabal list-bin exe:hanmoto)" members --help
"$(cabal list-bin exe:hanmoto)" help members
```

Milestone 4 needs Shomei's binaries as well, with `EN_SERVER` and `EN_MIGRATE` still exported.
Build them from the checkout that `mori registry show shinzui/shomei --full` reports; both
executables are in its `shomei-server` package.

```bash
cd /Users/shinzui/Keikaku/bokuno/shomei
cabal build exe:shomei-server exe:shomei-admin
export SHOMEI_SERVER="$(cabal list-bin exe:shomei-server)" SHOMEI_ADMIN="$(cabal list-bin exe:shomei-admin)"
cd /Users/shinzui/Keikaku/bokuno/hanmoto
just membership-test
just repository-publish-test
just interface-test
just docs-check
just format
```

`just interface-test` installs a pinned Playwright package with `npm`, so it needs network access.
It is here because it is the only real-provider journey that exercises team principals and the
collection schema-order probe, and both read the schema this plan edits.

```text
deployment membership acceptance: ok
```

During the scenario the three-entry batch looks like this, with exit status 1:

```json
{"results":[{"subject":"user_01jz4k8q2pe9vr7w1x0y3t5m6n","outcome":"already_member"},{"subject":"user_01jz4kc1m3hx5t9v2w4y6z8a0b","outcome":"enrolled"},{"subject":"not-a-user","outcome":"invalid"}]}
```

and the check of the person who is only on the linked team looks like this, with exit status 0:

```json
{"subject":"user_01jz4kd5r8n2p6q0s3v7w9x1yc","access":true,"direct":false,"viaTeam":true}
```


## Validation and Acceptance

The early interaction check is Milestone 1's En acceptance run: it is the only place where this
plan depends on behavior of an independently developed service, and it runs before any route or
command exists.

Required acceptance is the four criteria of IR-7, each observed in `just membership-test` against
two real standalone deployments.

For AC-1, two people on deployment `a` first get 403 from `GET /v1/session`. The operator runs
`hanmoto --server a --token-file <operator> members add <alice> <bob>` with no En key in the
environment; it exits 0 with `enrolled` twice. Both people then get 200 from `GET /v1/session` on
`a`. On `b`, a relationship query to `b`'s En for a `member` of the policy with either ID returns
nothing, and `hanmoto --server b --token-file <operator of b> members check <alice>` reports
`access`, `direct` and `viaTeam` all false.

For AC-2, `members check` on `a` reports `direct` true and `viaTeam` false for alice, `direct`
false and `viaTeam` true with `access` true for the person on the linked team, and all three false
for a person with neither. The sign-in comparison is `GET /v1/session` with each person's own
token: 200, 200 and 403 respectively. The person on the linked team has no `member` relationship
of their own, so their 200 is also the proof that the schema edit reached sign-in.

For AC-3, the owner, who is a member, holds `creator` and owns a publication, runs `members add`
for the person with neither grant: exit 1, a `permission_denied` problem on standard error whose
detail names `enroller`, the person still gets 403 from `GET /v1/session`, and En holds no
`member` relationship for them. Then alice, enrolled in AC-1, is refused when she requests the
owner's publication, when she tries to create a publication, when she calls
`GET /v1/admin/administrators`, and when she runs `members add` herself. After the owner runs
`hanmoto --server a roles grant --publication <publication> --principal <alice> --role viewer`,
which now succeeds because she is a member, she can open the publication.

For AC-4, `members add <alice> <erin> not-a-user` exits 1 and reports `already_member`, `enrolled`
and `invalid` in that order. `members add <alice> <erin>` then exits 0 with `already_member`
twice, and a relationship query to `a`'s En returns exactly one `member` relationship for each of
them.

Supporting checks, required to pass but not themselves the acceptance: the En acceptance run of
Milestone 1, which also reruns the collection scenarios on the combined schema; `just
management-test`, covering the route cases and the CLI cases against the fixture; `cabal test
hanmoto-api` and `just openapi-check`; `just cli-help-test` and `just cli-assist-test`;
`just repository-publish-test` and `just interface-test`, which show the schema change did not
disturb publishing, team principals or collections against real providers; and `just docs-check`.
Two more observations in `just membership-test` are supporting checks of the same kind. On the
third stack, whose En has the schema from before this plan, sign-in works and both member commands
fail with 503 `authorization_unavailable`, which is the rollout behavior the runbook describes. And
on `a`, the owner's `roles grant` to the person with neither grant exits 1 with `guidance` that
names `hanmoto members check`, which is the answer to IR-7's complaint about a misleading
permission error.

Not in scope, and not to be added to acceptance without a decision: removing members from the CLI,
enrolling agents or teams, listing all members, a durable audit record of enrollments, a session
capability for enrollment, and the Labs rollout.


## Idempotence and Recovery

Every step can be repeated. The schema edit only adds relations and widens permissions, and En's
schema check confirms that no stored relationship is stranded before a deployment loads it.
Reverting to the old schema later would strand `enroller` relationships, so remove those first if a
rollback is ever needed; direct `member` relationships written by enrollment remain valid under
either schema.

Enrollment itself is idempotent: a repeated request finds the direct membership and reports
`already_member`, and En ignores a repeated relationship write. If a request fails with 503 or the
connection drops, rerun the same command; if En applied the write before the failure, the rerun
reports `already_member` instead of `enrolled`, and the access is the same. A mistaken enrollment
is undone by submitting the same `member` relationship under `deletes` to En, as the runbook
describes for administrators.

If the member routes answer 503 `authorization_unavailable` on every attempt while publishing and
sign-in work, the deployment's En has not loaded the current schema, or its `EN_MAX_BATCH_SIZE` is
below the 300 pairs a full batch needs. Load the schema or raise the limit and retry; nothing was
written, because both failures happen before the write.

The disposable stacks live in temporary directories and are torn down by the scripts. The
Milestone 1 scratch services are stopped by saved process ID and `pg_ctl`; never stop them by
process name. `EnAcceptance.hs` needs a fresh En database per run.


## Interfaces and Dependencies

No new library or service is introduced. Hanmoto uses En's existing `POST /v1/check`,
`POST /v1/batch-check` and `POST /v1/relationships`; the tests also use
`POST /v1/relationships/query` with a subject filter. The En tenant of a deployment must have the
edited `config/publication.en` loaded before a server built from this plan is deployed, and must
accept batches of 300 pairs, which En's default limit of 1000 does.

In `hanmoto-server/src/Hanmoto/Server/Authority.hs`, at the end of Milestone 1:

```haskell
data Permission = … | Enroll

-- | How a person holds deployment access. 'access' is the decision sign-in makes.
data MemberAccess = MemberAccess
  { access :: !Bool,
    direct :: !Bool,
    viaTeam :: !Bool
  }

data Authority = Authority
  { …,
    -- One result per subject, in order, all from one consistent snapshot. En reports a
    -- permission its schema lacks as a denial here, so call this only after 'check' has
    -- allowed 'Enroll', which fails on such a schema.
    readMemberAccess :: !([Subject] -> IO (Either AuthorityFailure [MemberAccess])),
    -- Ensure each subject has a direct membership. Repeating it changes nothing.
    enrollMembers :: !([Subject] -> IO (Either AuthorityFailure ()))
  }
```

In `hanmoto-api/src/Hanmoto/Administration/Api.hs`, at the end of Milestone 2, with `Credentials`
and `Reply` from `Hanmoto.Api.Publication`, and `Capture`, `ReqBody`, `JSON` and `PUT` added to the
module's `Servant.API` import:

```haskell
data AdministrationRoutes mode = AdministrationRoutes
  { …,
    enroll ::
      mode :- "members" :> Credentials (ReqBody '[JSON] EnrollmentRequest :> Reply 'PUT "Members enrolled" EnrollmentResult),
    memberAccess ::
      mode :- "members" :> Capture "member" Text :> Credentials (Reply 'GET "A person's deployment access" MemberAccessView)
  }

data EnrollmentRequest = EnrollmentRequest {subjects :: ![Text]}

data EnrollmentResult = EnrollmentResult {results :: ![EnrollmentEntry]}

data EnrollmentEntry = EnrollmentEntry {subject :: !Text, outcome :: !EnrollmentOutcome}

-- Serialized as "enrolled", "already_member" and "invalid".
data EnrollmentOutcome = Enrolled | AlreadyMember | InvalidSubject

data MemberAccessView = MemberAccessView {subject :: !Text, access :: !Bool, direct :: !Bool, viaTeam :: !Bool}
```

`EnrollmentRequest` serializes as `{"subjects": [Text]}`, `EnrollmentResult` as
`{"results": [{"subject": Text, "outcome": "enrolled" | "already_member" | "invalid"}]}`, and
`MemberAccessView` as `{"subject": Text, "access": Bool, "direct": Bool, "viaTeam": Bool}`. The
operation IDs are `enrollMembers` and `getMemberAccess`. The problem code `member` (400) joins the
public catalog in `Hanmoto.Api.Result`. These names and wire shapes are the contract the CLI, the
OpenAPI document and any console build on. None of them may be called `Membership…`, a name the
collection routes own.

The CLI reaches the routes as `serviceClient.administration.enroll` and
`serviceClient.administration.memberAccess` from `Hanmoto.Client`, which requires no change. This
plan has no parent MasterPlan and no prerequisite plan.
[MasterPlan 7](../masterplans/7-group-publications-into-collections-that-share-permissions.md)
names it as a neighbor that shares the schema, `Authority`, the OpenAPI document and the CLI
parser, and its plans 35 to 40 are already in the tree this plan builds on.

Revision (2026-12-30). Reviewed against the working tree after the collections work landed, with a
scratch En run of the schema edit. Renamed the interface types that collided with the collection
routes' `MembershipResult`. Corrected the account of how En treats an unknown permission, made the
single `can_enroll` check an explicit precondition of both routes, and added a real-provider probe
of an En on the previous schema. Fixed the Milestone 1 commands, which named an ambiguous cabal
target and an API key En rejects as too short, and replaced the claim that the extended En suite
fails at the team assertion on the old schema. Pointed the role-grant guidance and the Milestone 4
scenario at the CLI role commands that IR-6 has since delivered.
