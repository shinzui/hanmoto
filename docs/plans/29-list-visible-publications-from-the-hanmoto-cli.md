---
id: 29
slug: list-visible-publications-from-the-hanmoto-cli
title: "List visible publications from the Hanmoto CLI"
kind: exec-plan
created_at: 2026-12-13T22:31:49Z
intention: "intention_01m9rrh4prem1r6ahpnvqtdryt"
provenance:
  created_by:
    model: "claude-opus-5-5"
    harness: "claude-code"
    at: 2026-12-13T22:31:49Z
  revisions:
    - model: "claude-opus-5-5"
      harness: "claude-code"
      at: 2026-12-13T23:20:09Z
      mode: "implement"
      note: "Milestone 1 and the documentation half of Milestone 2 implemented"
---

# List visible publications from the Hanmoto CLI

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Today the `hanmoto` command-line tool can publish, read one publication's revisions, move its current
revision, share it and associate it with a Mori project, but every one of those commands needs a
publication ID (`pub_…`) that the person must already know. There is no way to ask the CLI which
publications exist. A person who published a page from the browser, from another checkout, or before
`hanmoto.publications.json` existed has to open the web catalog, find the page and copy the ID out of
its URL before they can adopt it with `hanmoto publish PATH --publication PUB`. This happened while
refreshing `docs/artifacts/hanmoto-architecture.html` on Labs on 2026-12-13: the only way to find the
existing publication was to ask its owner for the URL.

After this change a person runs `hanmoto list` against any configured deployment and receives, as JSON
on standard output, every publication they are allowed to see on that deployment, newest change first,
with its ID, title, status, owner, current revision and Mori association. Optional flags narrow the
list the same way the web catalog does: by lifecycle (`--status active|archived`), by the caller's
relationship (`--relation any|owned|managed|editable`) and by a title substring (`--query TEXT`). The
list never reveals a publication the caller cannot view, because it uses the existing
`GET /v1/publications` route, which already intersects En's authorization lookup with the catalog.

To see it working, sign in to a deployment and run:

```bash
hanmoto --server labs list --query architecture | jq -r '.[] | "\(.publication)\t\(.title)"'
```

and observe a line such as `pub_01m91c17ggef2a4am0mz0dh6kf	Hanmoto Architecture`.


## Progress

- [x] M1. `hanmoto list` pages through `GET /v1/publications`, passes `--status`, `--relation` and
  `--query`, prints one JSON array, and is covered by the CLI acceptance test in
  `hanmoto-server/test/CliAcceptance.hs` (`just management-test` passes).
  Done 2026-12-13: `hanmoto list --help` prints the expected usage, `--relation nonsense` exits 2, and
  `just management-test` reports "All 1 tests passed" with the new list, query, relation, archived,
  privacy and invalid-value assertions.
- [ ] M2. The publishing guide, README and capability catalog describe `hanmoto list` as the way to
  find a publication to adopt, `just docs-check` passes, and the command has been run against a real
  deployment (Labs or a disposable stack) by a signed-in person.
  Handoff 2026-12-13: guide, README and CAP-6 updated with log lines; `just docs-check` passes. The run
  against Labs is still open: this session had no saved Labs sign-in, so the command waited on the
  browser and timed out. A signed-in person must run it and record the observation here.


## Surprises & Discoveries

- The management fixture's `member` token is a person with no role on the agent's publications, so the
  acceptance test proves the privacy rule directly: the person publishes "Member notes" through the
  CLI, the agent's `hanmoto list` omits it, and the person's `hanmoto list --relation owned` includes it.
  No reliance on the server listing tests was needed.
- `Hanmoto.Api` exports `ServiceApi`'s fields individually and `Main.hs` imported only `session`;
  `serviceClient.management.list` needs `ServiceApi (management, session)` in the import, otherwise
  GHC reports an unresolved `HasField "list"` with an ambiguous result type.


## Decision Log

- Decision: Print the complete filtered list as one JSON array of the server's `PublicationSummary`
  objects, gathering every page before printing, instead of a human-formatted table or one page at a
  time.
  Rationale: Every other `hanmoto` command prints JSON on standard output and problems as JSON on
  standard error, and `hanmoto revisions` already gathers every page into one array
  (`collectRevisions` in `hanmoto-client/app/Main.hs`). Keeping the same shape lets people and agents
  pipe the result into `jq` without learning a second format. A person's visible catalog is small;
  `--status`, `--relation` and `--query` narrow it further, and a `--limit` flag can be added later if
  a deployment's catalog grows large.
  Date: 2026-12-13

- Decision: Call the existing management route only. Add no server route, no administrator-wide
  listing and no local cache.
  Rationale: `GET /v1/publications` already applies En lookup, lifecycle, relationship and title
  filters before paging ([ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)).
  An administrator already sees every publication through inherited authority. Reusing the route keeps
  the privacy guarantee in one place.
  Date: 2026-12-13


## Outcomes & Retrospective

(To be filled during and after implementation.)


## Context and Orientation

Hanmoto is the publication service in this repository. A **publication** is a stable identity
(`pub_` followed by 26 base-32 characters, a TypeID) with a title, an owner, a lifecycle status
(`active` or `archived`) and a list of immutable **revisions** (`rev_…`). The CLI and the management
API are described for users in `docs/user/publish-and-revise.md` and `docs/user/publication-api.md`.

The CLI lives in the `hanmoto-client` package. `hanmoto-client/app/Main.hs` holds the command type
`Command`, the `optparse-applicative` parser in `parser`, and `execute`, which runs one command against
an authenticated `ClientConnection`. Before `execute` runs, `main` resolves the selected deployment
with `configure` from `hanmoto-client/app/CliConfig.hs` and signs in (a token file, an explicit token,
or personal browser sign-in through `hanmoto-client/app/PersonalAuth.hs` and the desktop credential
store in `hanmoto-client/app/CredentialStore.hs`). A new command therefore only needs a constructor,
a parser branch and an `execute` case; it gets deployment selection and sign-in for free.
`hanmoto-client/src/Hanmoto/Client.hs` exposes `serviceClient`, a Servant client generated from the API
type, and `publicationClient`, the per-publication routes.

The API types live in the `hanmoto-api` package. In `hanmoto-api/src/Hanmoto/Api/Publication.hs`,
`ManagementRoutes` has a `list` field for `GET /v1/publications`. It takes the standard credentials
(the `Authorization` header and an optional delegation header), a Relay page (`first`, default 20,
maximum 100, and an `after` cursor), and three optional query parameters: `status`
(`PublicationStatusFilter`: `active` or `archived`; the server defaults to `active`), `relation`
(`PublicationRelationFilter`: `any`, `owned`, `managed` or `editable`) and `q` (a title substring). It
answers a page of `PublicationSummary` records: `publication`, `title`, `description`, `status`,
`owner`, `createdAt`, `updatedAt`, `current` (the current revision summary, if any), `revisionCount`
and `association` (the Mori project and slug, if any). The client reaches it as
`serviceClient.management.list`.

"Relay page" means cursor pagination in the style of the Relay connection specification: each page
has `edges` (each with a `node`) and `pageInfo` with `hasNextPage` and `endCursor`. The CLI already
walks such pages in `collectRevisions` in `hanmoto-client/app/Main.hs`, using `forwardPage` from
`Relay.Pagination.Servant` and decoding the `PageOutcome` reply from `hanmoto-api/src/Hanmoto/Api/Page.hs`.
It guards against a server that repeats a cursor. The list command should follow the same pattern.

The CLI is exercised end to end by `hanmoto-server/test/CliAcceptance.hs`, function `exerciseCli`,
which the management test suite (`hanmoto-server/test/ManagementTest.hs`) calls against a real server
on a local port with a token file. It runs the built `hanmoto` executable with `--endpoint` and
`--token-file`, then decodes its JSON output. `just management-test` runs that suite; it needs the
development shell (`nix develop`) with PostgreSQL started as described in `README.md`.

Relevant ADRs: [ADR 011](../adr/011-page-listings-over-a-postgresql-catalog-intersected-with-en-lookup.md)
decides that user listings intersect En lookup with the PostgreSQL catalog and apply lifecycle, title
and relationship filters before paging, so a listing never reveals a publication the caller cannot
see or how many are hidden. [ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) decides
that the CLI resolves the target deployment from the selected profile before opening credentials or
repository bindings; `list` reads no repository state and inherits that selection.
[ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) fixes the
problem format the CLI already prints on standard error. No other ADR bears on this work.


## Plan of Work

Milestone 1 adds the command. In `hanmoto-client/app/Main.hs`, add a constructor
`List !(Maybe PublicationStatusFilter) !(Maybe PublicationRelationFilter) !(Maybe Text)` to `Command`.
In `parser`, add `Options.command "list"` with the description "List publications you can see", and
parse `--status STATUS`, `--relation RELATION` and `--query TEXT` as optional options. Parse the first
two with `Options.eitherReader` over `parseUrlPiece` from `Web.HttpApiData` (add `http-api-data` to the
`hanmoto` executable's `build-depends` in `hanmoto-client/hanmoto-client.cabal`; `hanmoto-api` already
depends on it), so the accepted words stay identical to the server's and an invalid value fails at parse
time with exit status 2. In `execute`,
add a `List` case that walks `serviceClient.management.list` page by page with `forwardPage 100`,
reusing the cursor-loop and `PageOutcome` decoding of `collectRevisions` (factor a small shared
helper, for example `collectPages`, rather than copying it), and prints the gathered
`[PublicationSummary]` with `printJson`. Problems keep flowing through `die`, so an unauthenticated
call prints the server's problem JSON on standard error and exits 1, like every other command.

Extend `hanmoto-server/test/CliAcceptance.hs` after the existing publish steps: run
`hanmoto list` and assert that the publication created earlier in `exerciseCli` appears with its title
"CLI report"; run `hanmoto list --query "CLI report"` and assert exactly that publication; run
`hanmoto list --status archived` and assert it is absent; and run `hanmoto list --relation nonsense`
and assert exit status 2 with nothing on standard output. If the test fixture creates more than 100
visible publications anywhere, also assert that the list contains them all; otherwise rely on the
shared page walker already proven by `revisions`.

Milestone 2 documents and proves the command. In `docs/user/publish-and-revise.md`, under "Remember
publications in Git", tell the reader to run `hanmoto list --query TITLE` to find the ID to adopt.
Add one line to the "Publish from the CLI" section of `README.md`. In
`docs/capabilities/manage-publications-from-an-interface.md`, mention the CLI listing in the prose and
add the CLI acceptance test as evidence, then add a log line to `docs/capabilities/log.md` and a line to
`docs/user/log.md` if that bundle keeps one for guide changes. Register this plan in
`mori/agent-plans.dhall` (use the `planned` helper first, `completed` when done). Finally run the
command as a signed-in person against a real deployment and record the observation (deployment alias,
date, number of publications returned, no IDs of other people's publications) in this plan.


## Concrete Steps

All commands run from the repository root, the checkout of `mori://shinzui/hanmoto`, inside `nix develop`.

Build the CLI and check that the subcommand is wired in:

```bash
cabal build exe:hanmoto
"$(cabal list-bin exe:hanmoto)" list --help
```

Expected, in part:

```text
Usage: hanmoto list [--status STATUS] [--relation RELATION] [--query TEXT]

  List publications you can see
```

Run the acceptance suite with PostgreSQL started in another shell
(`process-compose --no-server -f process-compose.yaml up`):

```bash
just management-test
```

Expected: the suite reports all tests passed, including the CLI acceptance case.

Try it against a configured deployment (personal sign-in opens the browser on first use):

```bash
hanmoto --server labs list --relation owned | jq 'length'
hanmoto --server labs list --query architecture | jq -r '.[] | "\(.publication)\t\(.title)"'
```

Validate the documentation bundles:

```bash
just docs-check
```


## Validation and Acceptance

The command is accepted when, against a server holding a publication titled "CLI report" that the
caller can view, `hanmoto list` exits 0 and prints a JSON array containing an object whose
`publication` is that publication's ID and whose `title` is "CLI report"; `--query "CLI report"`
returns only that object; `--status archived` returns an array without it; and an unknown
`--relation` value exits 2 without contacting the server. A publication the caller has no role on
must not appear: the acceptance test should create one with a second principal if the management
fixture already provides one (it provisions an agent and a person); otherwise rely on the server's
listing tests that already prove ADR 011's privacy rule, and note that in Surprises & Discoveries.
Finally, a signed-in person running `hanmoto --server <deployment> list` against a real deployment
sees the publications they expect, including one they created in the browser.


## Idempotence and Recovery

`hanmoto list` only reads. Running it any number of times changes nothing on the server or in the
working tree, and it writes no repository binding. The code change is additive; reverting the commit
removes the command without touching stored data or other commands.


## Interfaces and Dependencies

The command depends on `Hanmoto.Api.Publication.ManagementRoutes.list` and the types
`PublicationSummary`, `PublicationStatusFilter` and `PublicationRelationFilter` from
`hanmoto-api/src/Hanmoto/Api/Publication.hs`; on `Relay.Pagination.Servant.forwardPage` and
`Relay.Pagination` for paging; on `Hanmoto.Api.Page.PageOutcome` for decoding; and on
`optparse-applicative` for parsing. Its JSON output is exactly the server's `PublicationSummary`
encoding, so a server change to that record changes the CLI output with it; the OpenAPI document
`docs/openapi.json` (`listPublications`) is the reference for that shape. No new library is needed.
