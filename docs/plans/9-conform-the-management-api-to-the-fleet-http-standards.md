---
id: 9
slug: conform-the-management-api-to-the-fleet-http-standards
title: "Conform the management API to the fleet HTTP standards"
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
      at: 2026-11-27T14:08:54Z
      mode: "implement"
      note: "Implement and verify the shared management HTTP contract"
---

# Conform the management API to the fleet HTTP standards

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Hanmoto's management API is the HTTP interface under `/v1/publications` that people, agents and the `hanmoto` CLI use to create publications, upload and publish revisions, move the current revision, label, withdraw, share and erase. A browser UI is about to be built against it. A UI author needs three things the API does not reliably give today. Every failure has to arrive in one machine-readable shape, so the UI can show a sensible message and decide whether to retry. The published OpenAPI document has to describe the contract precisely enough to generate a client from it. And the browser has to be allowed to call the API at all from the UI's own web origin.

After this plan, every error the management API returns is an RFC 9457 problem document served as `application/problem+json`. A problem document is a small JSON object with the members `type`, `title`, `status`, `detail`, `code` and `retryable`, where `code` is the stable key a client branches on. That includes errors servant raises before a handler runs (an unparseable body, a bad path parameter, an unknown route, a wrong HTTP method) and unexpected crashes. The OpenAPI document `docs/openapi.json` declares a bearer security scheme, gives every operation a stable `operationId`, is written as sorted, indented JSON, and is pinned by tests that fail when a route is added without errors, security or regeneration. A browser served from an origin listed in the new setting `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS` can call the API. Its CORS preflight is answered, while other origins are refused. A Hurl suite proves the perimeter behavior against the real running executable. Hurl is a command-line HTTP test runner that reads plain-text `.hurl` files.

To see it working, start the server and run `curl -i http://127.0.0.1:8080/v1/publications`. Today it answers 401 with a problem body. After this plan it also carries `WWW-Authenticate: Bearer`. `curl -i http://127.0.0.1:8080/v1/nope` answers 404 with an `application/problem+json` body whose `code` is `not_found`, where today it returns a plain-text body. `just api-perimeter` runs the Hurl perimeter suite green.

This plan is EP-9 of [MasterPlan 2](../masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md). It is the root of that initiative. Every later child plan adds routes on top of the error contract, OpenAPI tests, CORS middleware and Hurl workspace defined here.


## Progress

- [x] 2026-11-27, M1. The shared error catalog, typed 500 arm, safe error details and HTTP formatters passed the OpenAPI, boundary and management suites.
- [x] 2026-11-27, M2. The OpenAPI suite passed 12 checks. Removing the publication-list operation ID made it fail, and restoring the mapping passed. `just openapi-check` passed against the regenerated artifact.
- [x] 2026-11-27, M3. The live Hurl perimeter suite passed seven requests on port 18080. The same standalone server with an empty allowlist returned 405 for preflight. `just api-validate` and `just test` passed.


## Surprises & Discoveries

Servant's 405, 406 and 415 bypass its error formatters. The management middleware renders all three from the catalog and derives `Allow` from the same route types as OpenAPI.

OpenAPI's generic schemas accepted omitted optional properties but rejected explicit nulls from existing management codecs. The generator preserves each derived property schema and adds the OpenAPI 3.1 null branch. DTO conformance validates encoded samples against the actual published schemas.

An existing container owned port 8080. Both fixture recipes now take a shared port argument. See [FRIC-14](../friction-log/14-the-default-perimeter-port-was-already-occupied.md).


## Decision Log

- Decision: Name the new 500 arm of `Outcome` `InternalFault`, not `Internal`.
  Rationale: `hanmoto-api/src/Hanmoto/Api/Publication.hs` already exports `ShareAudience = Internal | External`, and `hanmoto-server/src/Hanmoto/Server/Management.hs` imports both `Hanmoto.Api.Publication` and `Hanmoto.Api.Result` unqualified. A second `Internal` constructor would make every use ambiguous.
  Date: 2026-11-27.

- Decision: Rewrite servant's empty 405 responses into a problem document with a WAI middleware rather than accepting an empty 405.
  Rationale: The UI is a new client. A browser developer calling a route with the wrong method should see the same problem dialect as every other failure. No Hanmoto handler emits 405 itself, so an unconditional rewrite on `/v1/...` cannot clobber a handler's own body. This is the choice shomei made in `shomei-servant/src/Shomei/Servant/Middleware.hs` (mori://shinzui/shomei). The same middleware adds `WWW-Authenticate: Bearer` to every 401 on `/v1/...`. `MultiVerb`'s `RespondAs` alternatives carry no response headers, so the handler cannot add it.
  Date: 2026-11-27.

- Decision: Carry every existing `code` forward verbatim, including the two spellings `operation_key` and `idempotency_key` for a missing `Idempotency-Key`. The one exception is the `OperationKeyConflict` domain failure, which moves from `publication_conflict` to the existing `operation_key_conflict`.
  Rationale: The problem-details standard forbids renaming codes while reshaping. `operation_key_conflict` already names exactly this condition on the share, role and upload paths. Today the domain path reaches `publication_conflict` only through the catch-all that leaks `show` output, so no client can rely on that spelling for this condition.
  Date: 2026-11-27.

- Decision: CORS runs without credentials mode: no `Access-Control-Allow-Credentials` header, and only an exact origin echoed from the allowlist, never `*`.
  Rationale: The management API authenticates with an `Authorization: Bearer` header, never cookies. Allowing credentials would only widen the attack surface. Echoing the exact origin with `Vary: Origin` keeps shared caches correct even though management responses already carry `Cache-Control: private, no-store`.
  Date: 2026-11-27.


## Outcomes & Retrospective

The management boundary now serves catalog-backed problems, including a typed 500, and supports opt-in browser origins. The generated contract names all 27 operations and validates their response media and bearer security. [ADR 009](../adr/009-speak-one-problem-dialect-and-opt-in-cors-at-the-management-boundary.md) records the boundary decisions. FRIC-14 was resolved by adding a port override to both fixture recipes.


## Context and Orientation

Hanmoto is a Haskell service split into six Cabal packages at the repository root. `hanmoto-api` holds the HTTP contract as servant types. servant is a Haskell library that describes an HTTP API as a type and derives a server, a client and documentation from it. `hanmoto-server` holds the handlers and the executable `hanmoto-server`. `hanmoto-client` holds the typed client and the `hanmoto` CLI. `hanmoto-core` holds the domain, and `hanmoto-migrations` the database migrations. The resolved versions, from `dist-newstyle/cache/plan.json`, are servant and servant-server 0.20.3.0, openapi-hs 5.0.0, servant-openapi-hs 5.1.0, aeson-pretty 0.8.11, wai-extra 3.1.18 and settei 0.3.0.0, on GHC 9.12.4.

The route tree is in `hanmoto-api/src/Hanmoto/Api.hs` (the umbrella `ServiceApi` record with `health` and `management` fields) and `hanmoto-api/src/Hanmoto/Api/Publication.hs` (`ManagementRoutes` and `PublicationRoutes`). They are `NamedRoutes` records. A `NamedRoutes` record is a Haskell record where each field is one route. Every operation is a `MultiVerb`, a servant combinator whose type lists every status the operation can answer. Every operation uses the type alias `Reply method description result = MultiVerb method '[JSON, ProblemJson] (Responses description result) (Outcome result)`. Authentication is expressed by `Credentials api = Header "Authorization" Text :> Header "X-En-Biscuit" Text :> api`, which is two plain request headers, not a custom auth combinator. `X-En-Biscuit` carries an optional forwarded En proof from the Kikan front door.

The shared error tail is in `hanmoto-api/src/Hanmoto/Api/Result.hs`. `Problem` is the problem document. Its record field `problemType` is renamed to `type` on the wire by `problemField`, and it carries a Hanmoto-specific extension member `actualCurrent :: Maybe Text`, used by the `current_conflict` 409. `ProblemJson` is the `application/problem+json` content type. `Outcome a` is the handler result sum with constructors `Success`, `BadRequest`, `Unauthenticated`, `Forbidden`, `NotFound`, `Conflict`, `LimitExceeded` and `Unavailable`. `Responses description a` is the matching type-level list of `RespondAs` alternatives for statuses 200, 400, 401, 403, 404, 409, 413 and 503. The `AsUnion` instance mapping one to the other is written by hand, and its final clause is an exhaustiveness witness: matching the impossible position after the last alternative into `case impossible of {}` makes a new alternative fail to compile until the instance is updated. There is no 500 alternative today.

Handlers live in `hanmoto-server/src/Hanmoto/Server/Management.hs`. Each handler runs in `Operation a = ExceptT Failure IO a`, where `Failure` is a private sum (`Invalid code detail`, `Unauthorized`, `PermissionDenied`, `MissingOwner`, `Hidden`, `SourceMissing code detail`, `Rejected code detail`, `StaleCurrent current`, `Limit code detail`, `DependencyDown dependency`). The function `route` runs an operation and converts a failure with `failureResponse :: Failure -> Outcome a`, which builds a `Problem` inline. Three defects there matter for this plan. First, `domainFailure` maps every `Domain.PublicationFailure` constructor it does not name to `Rejected "publication_conflict" (showText other)`, which puts Haskell `show` output into `detail`. The constructors, from `hanmoto-core/src/Hanmoto/Publication/Revision.hs`, are `PublicationMissing`, `PublicationAlreadyExists`, `InvalidLifecycle PublicationStatus`, `CurrentConflict (Maybe RevisionId)`, `InvalidRevision RevisionId`, `RevisionAlreadyExists RevisionId`, `InvalidReplacement`, `InvalidMetadata`, `SequenceExhausted`, `OperationKeyConflict`, `ConcurrentWrite` and `PublicationStreamFailure`. Second, `manifestFailure` maps the remaining `Manifest.ManifestError` constructors (`DuplicatePath`, `MissingEntry`, `EntryIsNotHtml`, from `hanmoto-core/src/Hanmoto/Publication/Manifest.hs`) to `Invalid "manifest" (showText failure)`. Third, `db` maps every Kiroku `StoreError` to the retryable `database_unavailable` 503, even when the error is a decode failure that no retry can fix. Titles are assigned inline, so one code could drift to two titles.

The application is assembled in `hanmoto-server/src/Hanmoto/Server/App.hs`. `mkApp` (management disabled) and `mkAppWithManagement` call `genericServe`, which installs servant's default `ErrorFormatters`. Those defaults answer a malformed body, path, query or header with a plain-text 400 and an unknown route with an empty 404. servant raises 405, 406 and 415 outside the formatters with an empty body. `protectManagement` adds `Cache-Control: private, no-store` and `Referrer-Policy: no-referrer` to `/v1/publications/...` responses. The viewer and guest shell are wrapped around the servant application, so their own paths never reach servant.

The OpenAPI document is generated by `hanmoto-api/src/Hanmoto/Api/OpenApi.hs` (`openApi`, derived with `toOpenApi (Proxy @(NamedRoutes ServiceApi))`, the same proxy the server serves). It is printed by the `hanmoto-openapi` executable (`hanmoto-api/app/OpenApiMain.hs`, currently `LBS.putStrLn (encode openApi)`, which is one line with unsorted keys). The `justfile` recipes `openapi` and `openapi-check` redirect that output into `docs/openapi.json` and diff it. The tests in `hanmoto-api/test/OpenApiTest.hs` (suite `hanmoto-api-openapi`) check a few specific operations. Today the document has 22 paths and 27 operations, no `operationId`s and no `securitySchemes`, and it shows `Authorization` as an ordinary header parameter.

Configuration uses Settei, a typed configuration library. `hanmoto-server/app/Standalone.hs` defines `StandaloneConfig` and `standaloneConfig`. Each management setting has a key `management.<name>` built by `managementKey`, bound to an environment variable by the `hanmotoBindings` list (`("SHOMEI_URL", "shomei-url")` binds `HANMOTO_SHOMEI_URL`, and so on). `withStandalone` builds the `Management` record (defined in `Management.hs`) that `mkAppWithManagement` receives. It does not contact Shomei or En at startup, so a server with management enabled boots with unreachable provider URLs and still answers unauthenticated requests. That makes local perimeter testing possible. The gateway's `HANMOTO_SHELL_ORIGINS` setting in `hanmoto-server/gateway-app/Main.hs` shows the house style for a comma-separated origin list (`Text.splitOn ","`, then strict per-origin parsing).

Hurl tests live under `tests/api/` (today only `tests/api/health.hurl`). The workspace file `hurl-workbench.dhall` registers fragments, workflows, recipes (each with a `Safety` of `ReadOnly` or `Mutating`) and suites for the `hurl-workbench` tool provided by `nix/keiro-dev-tools.nix`. Parameters have a `kind` of `Plain`, `Secret` or `Generated`. Secrets cannot have a committed default and can name an `environment` variable. The `justfile` recipes `api-validate`, `api-render` and `api-test` drive it.

Relevant decisions. [ADR 005](../adr/005-gate-management-on-publication-authority.md) requires a verified caller and an En decision for every management action, and says the server may surface a dependency outage without disclosing publication metadata. This plan keeps that property: a 503 says which dependency is down (`authorization_unavailable`, `database_unavailable`, `storage_unavailable`) and nothing about the publication. CORS preflight happens before authentication and reveals nothing. The governing standards are mori://shinzui/haskell-jitsurei/docs/api-servant-routes (`NamedRoutes`, `MultiVerb`, choosing 500 versus 503), mori://shinzui/haskell-jitsurei/docs/api-rfc9457-problem-details (wire shape, catalog pattern, formatters, the 405 decision), mori://shinzui/haskell-jitsurei/docs/api-openapi-from-types (derived artifact, `operationId`s, conformance tests) and mori://shinzui/haskell-jitsurei/docs/api-hurl-integration-testing (resource-family layout, perimeter suite, secrets). No other local ADR bears on this work.

Coordination. [MasterPlan 1](../masterplans/1-bootstrap-the-hanmoto-publication-service.md) EP-4 ([docs/plans/4-authorize-management-commands-and-ship-the-publishing-cli.md](4-authorize-management-commands-and-ship-the-publishing-cli.md)) is In Progress on the same route tree and owns its original shape. Pull its latest commits before editing `Result.hs` or `Management.hs`. Later plans of MasterPlan 2 consume what this plan defines (see Interfaces and Dependencies). They add problem codes only through the catalog, and they add paths to the OpenAPI tests' served-path list.


## Plan of Work

### Milestone 1: one error dialect

At the end of this milestone, every response with status 400 or above from `/v1/...` and every unknown route is a problem document from one catalog.

In `hanmoto-api/src/Hanmoto/Api/Result.hs`, introduce a single aeson `Options` value, `problemJsonOptions`, that renames `problemType` to `type`. Use it in the `ToJSON` and `FromJSON` instances and, through `fromAesonOptions`, in `ToSchema`, so the codec and the schema cannot disagree. Keep the `actualCurrent` extension member exactly as it is on the wire today (currently encoded as `null` when absent), so this milestone changes no successful client decode. Add the constructor `InternalFault !Problem` to `Outcome` and the alternative `RespondAs ProblemJson 500 "Internal fault" Problem` to `Responses`, placed after 413 and before 503 so statuses stay ascending. Then extend the hand-written `AsUnion` instance by one position and move the exhaustiveness witness one shift further. Do not switch to `GenericAsUnion`.

Add the problem catalog to the same module. A `ProblemSpec` is a record of `code :: Text`, `status :: Int`, `title :: Text` and `retryable :: Bool`. Write one top-level value per code, `problemCatalog :: [ProblemSpec]` listing all of them, and two renderers. `problem :: ProblemSpec -> Text -> Problem` fills `type = "about:blank"`, the spec's title, status, code and retryable, and the request-specific `detail`, with `actualCurrent = Nothing`. `problemOutcome :: ProblemSpec -> Text -> Outcome a` chooses the `Outcome` constructor from the spec's status and calls `error` only for a status that has no constructor. The catalog test below makes that branch unreachable. Find every existing code with this command:

```bash
cd /Users/shinzui/Keikaku/bokuno/hanmoto
grep -n -E '(Invalid|Rejected|Limit|SourceMissing|DependencyDown|parseIdentifier) "' hanmoto-server/src/Hanmoto/Server/Management.hs
```

Every code it prints gets a catalog entry with its current status and a stable title. Keep the titles `failureResponse` uses today where they are already stable per code: "Invalid request" for 400s, "Authentication required", "Permission required", "Accountable owner required", "Publication or revision unavailable", "Discussion source unavailable", "Conflict", "Current revision changed", "Publication limit exceeded" and "Dependency unavailable". The 503 codes are `authorization_unavailable`, `database_unavailable` and `storage_unavailable`, plus any others the grep shows, and are the only retryable ones. Add the new codes `internal_error` (500, "Internal fault", not retryable), `not_found` (404, "Not found", for servant's unknown-route formatter), `method_not_allowed` (405, "Method not allowed"), `body_parse_error` (400, "Bad request") and `bad_request` (400, "Bad request"). `method_not_allowed` has no `Outcome` constructor because only the middleware emits it, so give `problemOutcome` a total fallback for it, or keep a separate `middlewareOnly` list that the catalog test exempts from the outcome check.

In `hanmoto-server/src/Hanmoto/Server/Management.hs`, make `failureResponse` render only through `problemOutcome` and catalog values, and delete the inline `problem` helper. Give `Failure` a new constructor `Broken !Text` that maps to `internal_error`. Replace the catch-all in `domainFailure` with one explicit case per `Domain.PublicationFailure` constructor so that no `showText` remains. `PublicationAlreadyExists` maps to the existing `publication_exists` 409, and `OperationKeyConflict` to the existing `operation_key_conflict` 409 (see the Decision Log). `InvalidLifecycle status`, `RevisionAlreadyExists`, `InvalidReplacement` and `SequenceExhausted` keep the code `publication_conflict` with fixed prose such as "The publication is archived" or "The replacement revision is not eligible". The remaining constructors keep their current mapping. Do the same for `manifestFailure`. `DuplicatePath`, `MissingEntry` and `EntryIsNotHtml` keep code `manifest`, with fixed prose that names the path as text through the path's text accessor in `Hanmoto.Publication.Manifest`, never through `show`. Search for any remaining `showText` in a `detail` position; the byte and file limits in `Limit` details are numbers rendered on purpose and may stay.

Classify store errors as well. Read the `StoreError` constructors in the Kiroku source (run `mori registry show shinzui/kiroku --full`, then open `kiroku-store/src/Kiroku/Store/Error.hs`). Change `db` so that connection, pool, timeout and serialization-conflict errors stay `DependencyDown "database"` (503, retryable), while decode or corrupt-data errors become `Broken "database"` (500, not retryable). If every constructor is plainly a connectivity fault, leave `db` alone and record that in Surprises & Discoveries.

Create `hanmoto-server/src/Hanmoto/Server/Problem.hs` and list it in `hanmoto-server/hanmoto-server.cabal`. It holds the parts that need `servant-server` and `wai`, which `hanmoto-api` must not depend on:

- `problemServerError :: ProblemSpec -> Text -> ServerError` sets the body, the status and `Content-Type: application/problem+json`.
- `problemFormatters :: ErrorFormatters` sets all four hooks. The body-parse hook answers `body_parse_error`, the URL-parse and header-parse hooks `bad_request` (with servant's message as `detail`, which describes the request rather than server internals), and the not-found hook `not_found`.
- `problemMiddleware :: Middleware`, for responses on paths starting with `v1`, rewrites any 405 into the `method_not_allowed` document and keeps its `Allow` header. It also appends `WWW-Authenticate: Bearer` to any 401.
- `problemOnException :: SomeException -> Response` renders `internal_error`.

In `hanmoto-server/src/Hanmoto/Server/App.hs`, replace `genericServe` with `serveWithContext (Proxy @(NamedRoutes ServiceApi)) (problemFormatters :. EmptyContext) server` in both `mkApp` and `mkAppWithManagement`, where `server` is the existing `ServiceApi (AsServerT Handler)` record. `serveWithContext` with a `NamedRoutes` proxy accepts that record directly, and the proxy is the same one `OpenApi.hs` describes. `Servant.Server.Generic.genericServeTWithContext id` is an equivalent spelling that also exists in servant-server 0.20.3.0. Use whichever compiles cleanly. Wrap the result with `problemMiddleware` inside `protectManagement`, so the cache headers still apply to the rewritten bodies. In `hanmoto-server/app/Main.hs`, pass `Warp.setOnExceptionResponse problemOnException` through `Warp.runSettings` instead of `Warp.run`, so an uncaught exception yields a problem document instead of Warp's plain "Something went wrong".

Tests for this milestone:

1. A unit test added to `hanmoto-api/test/OpenApiTest.hs` (suite `hanmoto-api-openapi`, which already depends on aeson). It encodes a sample `Problem` and asserts that the object's keys are exactly `actualCurrent`, `code`, `detail`, `retryable`, `status`, `title` and `type`, so a later "cleanup" cannot ship `problemType`.
2. A catalog test in the same suite. It asserts that codes are unique, that each code has exactly one title, that `retryable` is true exactly for status 503, and that every non-middleware spec's status has an `Outcome` constructor.
3. A new test suite `hanmoto-server-boundary` (`hanmoto-server/test/BoundaryTest.hs`, built with `tasty`, `tasty-hunit` and `wai-extra`'s `Network.Wai.Test`). It needs no database. It builds the application with `mkApp` and a trivially healthy probe and asserts the following: `GET /v1/nope` is 404 with `Content-Type` `application/problem+json` and `code` `not_found`; `GET /v1/publications` with no `Authorization` header is 401 `invalid_credentials` with `WWW-Authenticate: Bearer`; `PUT /v1/publications/pub_x` with `Authorization: Bearer x` and the body `{` is 400 `body_parse_error`; and `PATCH /v1/publications` is 405 `method_not_allowed`. The 401 path never contacts a provider, because `authenticateCaller` rejects the missing header before calling Shomei. Add `just boundary-test` running `cabal test hanmoto-server:hanmoto-server-boundary`.
4. Update `hanmoto-server/test/ManagementTest.hs` wherever it matches on the old `publication_conflict` code for an operation-key conflict.

### Milestone 2: a contract the document guarantees

At the end of this milestone, `docs/openapi.json` is a deterministic, sorted artifact, and tests fail on any drift between routes and document.

In `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`, enrich the derived document with three facts the types cannot carry. Use lenses from `Data.OpenApi`, keep every orphan instance confined to this module under `-Wno-orphans`, and keep the existing `ProbeStatus` nullability correction.

First, a security scheme. Add `components . securitySchemes` with one scheme named `shomeiBearer` of type HTTP bearer, with a description saying the token is a Shomei access token. For every operation whose path starts with `/v1/`, set `security` to require `shomeiBearer` and remove the `Authorization` header parameter. OpenAPI 3.1 ignores an `Authorization` header parameter, and its presence confuses generated clients. Leave `X-En-Biscuit` and `Idempotency-Key` as documented header parameters.

Second, stable `operationId`s. Keep an explicit table from (method, path) to name in this module. Do not derive names from the path, because `PUT /v1/publications/{publication}` creates while `PATCH` on the same path retitles, and a path-derived name would hide that. The names are `getLiveness`, `getReadiness`, `listPublications`, `createPublication`, `getPublication`, `retitlePublication`, `erasePublication`, `archivePublication`, `restorePublication`, `getCurrentRevision`, `setCurrentRevision`, `getDiscussionSource`, `validateDiscussionPassage`, `resolveDiscussionPassage`, `getLabelledRevision`, `setRevisionLabel`, `transferPublicationOwner`, `publishRevision`, `listRevisions`, `getRevision`, `issueViewGrant`, `withdrawRevision`, `setPublicationRole`, `createShare`, `revokeShare`, `prepareUpload` and `uploadFile`. That covers the 27 operations and matches the `NamedRoutes` field names where one exists. Apply the table with an indexed traversal over `paths`.

Third, keep `info` and add a one-sentence `info . description`.

In `hanmoto-api/app/OpenApiMain.hs`, print with `Data.Aeson.Encode.Pretty.encodePretty' defConfig {confIndent = Spaces 2, confCompare = compare}` followed by a newline, and add `aeson-pretty >=0.8 && <0.9` to the `hanmoto-openapi` executable's `build-depends`. The existing `justfile` recipes keep working because they redirect stdout. Regenerate with `just openapi` and commit the artifact. Expect a large one-time diff, because the file changes from one line to sorted, indented JSON.

Rewrite `hanmoto-api/test/OpenApiTest.hs` around these invariants, keeping the existing specific cases:

1. The served path set is exactly the sorted list of the 22 current paths, written literally in the test. Later plans append to that list.
2. Every operation declares at least one response with status 400 or above, except those named in `cannotFailOperations` (empty for now; the health probes already declare 503).
3. Every response with status 400 or above has content keyed by `application/problem+json`, except operations named in `nonProblemErrorOperations`. That covers `getLiveness` and `getReadiness`, whose 503 is a structured probe status rather than a problem document. EP-10 adds its paginated operations here, because their 400 is the released `RelayPageError`.
4. Every `/v1/` operation carries the `shomeiBearer` security requirement, and no operation lists an `Authorization` header parameter.
5. Every operation has a non-empty `operationId`, and the `operationId`s are unique.
6. `Data.OpenApi.validateToJSON` returns no errors for sample values of `Problem`, `PublicationView`, `PublicationPage`, `MutationResult`, `PublishResult`, `RevisionView`, `ShareCreated`, `ViewGrant` and `PrepareResult`. Include samples with `Nothing` in optional fields.

The `OpenApi.hs` comment already notes that openapi-hs 5.0 omits nullability for `Maybe` record fields, so check 6 may fail on `null` values. If it does, do not change the wire format. Add a generic post-pass in `OpenApi.hs` that marks every non-required property of the affected schemas as accepting `null`, the same way `ProbeStatus.failingSince` is corrected today. Then record the finding in Surprises & Discoveries.

### Milestone 3: the browser boundary and the live perimeter

At the end of this milestone, a browser on a configured origin can call the API, and the live executable's perimeter is pinned by Hurl.

Create `hanmoto-server/src/Hanmoto/Server/Cors.hs` exporting `managementCors :: [Text] -> Middleware`. A WAI middleware is a function that wraps the whole application and can inspect or rewrite every request and response. The middleware acts only on paths starting with `v1`. With an empty origin list it passes requests through untouched. Otherwise it reads the request's `Origin` header.

- An `OPTIONS` request carrying `Access-Control-Request-Method` is a preflight, the check a browser makes before a cross-origin call with custom headers. When its origin is exactly one of the configured origins, answer it directly with 204, without reaching servant or authentication. The headers are `Access-Control-Allow-Origin: <origin>`, `Access-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE`, `Access-Control-Allow-Headers: Authorization, Content-Type, Idempotency-Key, X-En-Biscuit`, `Access-Control-Max-Age: 600` and `Vary: Origin`. When the origin is not allowed, answer 403 with a `cors_origin_denied` problem document (add that code to the catalog: status 403, title "Origin not allowed").
- On an ordinary request from an allowed origin, add `Access-Control-Allow-Origin: <origin>`, `Vary: Origin`, and `Access-Control-Expose-Headers: WWW-Authenticate, Retry-After, Content-Length` to the response, whatever its status, so the UI can read error bodies.
- On a request from a disallowed origin, add no CORS headers. The browser then withholds the response, and server-side behavior is unchanged.
- Never send `Access-Control-Allow-Credentials`.

Later plans that add request or response headers extend these two lists. Name them as exported constants `allowedRequestHeaders` and `exposedResponseHeaders`.

Add the setting in `hanmoto-server/app/Standalone.hs`. Add a field `allowedOrigins :: ![Text]` to `StandaloneConfig`, read from key `management.allowed-origins` with a default of the empty list. Parse it like the gateway's shell origins: split on commas and strip each part. Each part must pass the existing `originValue False` check (an HTTPS origin or numeric loopback HTTP, with no path), and the parser rejects `*` with a clear message. Add `("MANAGEMENT_ALLOWED_ORIGINS", "allowed-origins")` to `hanmotoBindings`, which binds `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`. Add a matching field `allowedOrigins :: ![Text]` to `Management` in `Management.hs`, filled by `withStandalone`, and apply `managementCors settings.allowedOrigins` outermost in `mkAppWithManagement`. Outermost means it also wraps the viewer and guest-shell layers, which ignore non-`v1` paths. Update every other construction of `Management` (search with `grep -rn "Management (" hanmoto-server`) to pass `[]`. Extend `BoundaryTest.hs` to wrap the app with `managementCors ["https://ui.hanmoto.test"]` and assert four things: an allowed preflight returns 204 with the headers above; a disallowed preflight returns 403 `cors_origin_denied`; an unauthenticated `GET` from the allowed origin is 401 and carries `Access-Control-Allow-Origin`; and with an empty list, a preflight falls through to servant, which answers 405 `method_not_allowed`.

Now the Hurl suite. Follow mori://shinzui/haskell-jitsurei/docs/api-hurl-integration-testing:

- Create `tests/api/README.md`. It states how to start the perimeter server (the recipe below), the fixture requirements (none for perimeter; for the authenticated fragment, a Shomei person token whose subject is a creator on `publication_policy:hanmoto`), which fragments are default-safe, that `publications.hurl` mutates state and is opt-in, and how secrets are supplied.
- Create `tests/api/vars.env` containing only `base_url=http://127.0.0.1:8080` and `ui_origin=https://ui.hanmoto.test`.
- Create `tests/api/perimeter.hurl`. Its blocks check:
  - unauthenticated `GET /v1/publications`: 401, `Content-Type` contains `application/problem+json`, `$.code == "invalid_credentials"`, `$.status == 401`, `$.retryable == false`, and a `WWW-Authenticate` header containing `Bearer`;
  - `GET /v1/nope`: 404 `not_found`;
  - `PUT /v1/publications/pub_01perimeter` with a bearer header and body `{`: 400 `body_parse_error`;
  - `PATCH /v1/publications`: 405 `method_not_allowed`;
  - preflight `OPTIONS /v1/publications` from `{{ui_origin}}`: 204 with `Access-Control-Allow-Origin == "{{ui_origin}}"` and `Access-Control-Allow-Headers` containing `Idempotency-Key`;
  - the same preflight from `https://evil.example`: 403 `cors_origin_denied`;
  - an unauthenticated `GET /v1/publications` from `{{ui_origin}}`: 401 carrying `Access-Control-Allow-Origin`.
- Create the opt-in `tests/api/publications.hurl`. With `Authorization: Bearer {{person_token}}`, it creates a publication with `PUT /v1/publications/{{publication_id}}` and an `Idempotency-Key`, reads it back with `GET`, and asserts the title. It replays the same create with the same key and asserts the same body. It retitles with `PATCH`. It asserts that `GET /v1/publications/{{publication_id}}/current` is 404 `publication_unavailable` for a draft with no revision. Finally it erases with `DELETE`. `publication_id` is a fresh `pub_` TypeID supplied per run, because a reused ID would collide with the reserved identity.
- Register both in `hurl-workbench.dhall` as fragments `perimeter` and `publications`, as workflows of the same names, and as recipes. `perimeter` is `Schema.Safety.ReadOnly` with a `ui_origin` plain parameter. `publications` is `Schema.Safety.Mutating` with `person_token` as a `Secret` parameter whose `environment` is `HANMOTO_TEST_PERSON_TOKEN`, and `publication_id` as a plain parameter without a default. Add `perimeter` to a new suite `perimeter`, and leave the existing `smoke` suite unchanged.
- Add a `justfile` recipe `api-perimeter-server`. It builds `exe:hanmoto-server`, provisions the scratch database the same way `just share-test` does, and starts the server on 127.0.0.1:8080 with management enabled. The settings are filesystem storage under a temporary directory, loopback provider URLs that nothing listens on (`HANMOTO_SHOMEI_URL=http://127.0.0.1:9`, `HANMOTO_EN_URL=http://127.0.0.1:9`), dummy client credentials, a fixture view-signing seed written to the temporary directory, and `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS=https://ui.hanmoto.test`. Write the process ID to a pid file under the temporary directory so it can be stopped with `kill`, never by process name. If Settei requires other settings, the startup error names them. Add a recipe `api-perimeter` that runs `hurl-workbench --workspace hurl-workbench.dhall test suite perimeter`.

At completion, write the ADR "Speak one problem dialect and opt-in CORS at the management boundary". Use the next free number in `docs/adr/` at that time (009 if nothing else has landed). Follow the existing convention of a file named `NNN-slug.md` with the heading `# ADR NNN. Title`, a status line, and Context, Decision and Consequences sections, as in `docs/adr/005-gate-management-on-publication-authority.md`. It records the one problem catalog, the 405 rewrite and `WWW-Authenticate` middleware, the 500-versus-503 split for store errors, CORS as an exact-origin allowlist without credentials that is off by default, and the preflight answered before authentication. It cites ADR 005, mori://shinzui/haskell-jitsurei/docs/api-rfc9457-problem-details and mori://shinzui/haskell-jitsurei/docs/api-servant-routes.


## Concrete Steps

All commands run from the repository root, `/Users/shinzui/Keikaku/bokuno/hanmoto`, inside `nix develop`.

Before starting, confirm that the tree builds and the existing suites pass, so later failures are attributable:

```bash
cabal build all
cabal test hanmoto-api:hanmoto-api-openapi hanmoto-server:hanmoto-server-health
just openapi-check
```

After Milestone 1:

```bash
cabal test hanmoto-api:hanmoto-api-openapi hanmoto-server:hanmoto-server-boundary
just management-test
grep -n 'showText other\|"manifest" (showText' hanmoto-server/src/Hanmoto/Server/Management.hs
```

The last command must print nothing. A boundary test run should end like this:

```text
All 4 tests passed
```

After Milestone 2:

```bash
just openapi
git diff --stat docs/openapi.json
cabal test hanmoto-api:hanmoto-api-openapi
just openapi-check
python3 -c "import json;d=json.load(open('docs/openapi.json'));print(sorted(d['components']['securitySchemes']));print(len({o['operationId'] for p in d['paths'].values() for o in p.values()}))"
```

The Python check prints:

```text
['shomeiBearer']
27
```

After Milestone 3, in one terminal:

```bash
just api-perimeter-server
```

and in another:

```bash
just api-validate
just api-perimeter
curl -si -X OPTIONS http://127.0.0.1:8080/v1/publications -H 'Origin: https://ui.hanmoto.test' -H 'Access-Control-Request-Method: GET' | head -5
```

The `curl` output should begin:

```text
HTTP/1.1 204 No Content
Access-Control-Allow-Origin: https://ui.hanmoto.test
```

Stop the server with `kill "$(cat <tmpdir>/server.pid)"`, using the path the recipe prints. To run the opt-in authenticated fragment, start the full stack the way `tests/acceptance/standalone-management.py` does, export `HANMOTO_TEST_PERSON_TOKEN`, and run `hurl-workbench --workspace hurl-workbench.dhall test recipe publications --allow-mutating --variable publication_id=<fresh pub_ id>`. Check the exact flag spelling with `hurl-workbench --help`.


## Validation and Acceptance

The plan is accepted when all of the following hold.

The error contract holds on the live wire. Against the perimeter server, `curl -si http://127.0.0.1:8080/v1/publications` returns `HTTP/1.1 401`, `Content-Type: application/problem+json`, `WWW-Authenticate: Bearer` and a body whose `code` is `invalid_credentials`. `curl -si http://127.0.0.1:8080/v1/nope` returns 404 with code `not_found`, where before this plan it returned an empty or plain-text body. `curl -si -X PATCH http://127.0.0.1:8080/v1/publications` returns 405 with code `method_not_allowed` and an `Allow` header, where before this plan it returned an empty body. No problem `detail` anywhere contains Haskell constructor syntax, and the grep in Concrete Steps prints nothing.

The contract document is pinned. `cabal test hanmoto-api:hanmoto-api-openapi` passes. Deleting a `MultiVerb` error alternative from `Responses` fails test 2 or test 3, adding a route without regenerating fails `just openapi-check`, and adding a route without an `operationId` table entry fails test 5. Demonstrate one of these by a temporary local edit, then revert it.

The browser boundary works and is off by default. `BoundaryTest.hs` covers allowed preflight, denied preflight, CORS headers on an error response and the empty-list fall-through. `just api-perimeter` passes against the live executable. Starting the server without `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS` makes the allowed-origin preflight fall through to 405, which shows that CORS is opt-in.

Existing behavior is preserved. `just management-test` passes with only the operation-key code updated in its assertions, and `just test` passes. The CLI still decodes every success, because successful bodies are unchanged.

Proposed but not required: an `openapi.hurl` fragment needs the server to expose its document, and it does not do so today. Adding a document route is out of scope.


## Idempotence and Recovery

Every step is additive or a regeneration and can be repeated. `just openapi` overwrites `docs/openapi.json` deterministically, so running it twice yields no diff. The boundary test suite needs no database. `api-perimeter-server` uses a fresh temporary directory and scratch database on each run and records its process ID, so a stuck server is stopped with `kill <pid>` after confirming the port with `lsof -i tcp:8080`. Never stop it by process name. The opt-in `publications.hurl` fragment erases what it creates, and a failed run leaves at most one publication with the supplied ID, which the next run avoids because it uses a fresh ID. If the switch from `genericServe` to `serveWithContext` fails to typecheck, fall back to `genericServeTWithContext id` from `Servant.Server.Generic`, which has the same semantics. Reverting this plan is a revert of its commits. No migration or stored data changes.


## Interfaces and Dependencies

This plan has no hard dependency. It shares `hanmoto-api/src/Hanmoto/Api/Publication.hs` and `hanmoto-server/src/Hanmoto/Server/Management.hs` with [MasterPlan 1](../masterplans/1-bootstrap-the-hanmoto-publication-service.md) EP-4, so rebase onto it first.

Later plans of MasterPlan 2 (EP-10 through EP-14) consume these interfaces:

- In `hanmoto-api/src/Hanmoto/Api/Result.hs`, the types `Outcome a` (constructors `Success`, `BadRequest`, `Unauthenticated`, `Forbidden`, `NotFound`, `Conflict`, `LimitExceeded`, `InternalFault`, `Unavailable`), `Responses description a` (statuses 200, 400, 401, 403, 404, 409, 413, 500, 503, with the hand-written `AsUnion`), `Problem`, `ProblemJson` and `problemJsonOptions`. The same module exports the catalog API `ProblemSpec (..)`, `problemCatalog :: [ProblemSpec]`, `problem :: ProblemSpec -> Text -> Problem` and `problemOutcome :: ProblemSpec -> Text -> Outcome a`, plus one exported `ProblemSpec` value per code, named in camelCase after the code (`invalidCredentials`, `permissionDenied`, `publicationUnavailable`, `currentConflict`, `internalError`, `notFound`, `corsOriginDenied`, and so on). A later plan adds a code by adding a value and listing it in `problemCatalog`, and never builds a `Problem` by hand. The `current_conflict` problem keeps setting `actualCurrent`, either with a dedicated helper `currentConflictProblem :: Maybe Text -> Problem` or through record update on the result of `problem`.
- In `hanmoto-server/src/Hanmoto/Server/Problem.hs`: `problemServerError`, `problemFormatters`, `problemMiddleware` and `problemOnException`.
- In `hanmoto-server/src/Hanmoto/Server/Cors.hs`: `managementCors :: [Text] -> Middleware`, `allowedRequestHeaders :: [HeaderName]` and `exposedResponseHeaders :: [HeaderName]`. New headers are added to these lists.
- The `Management` record field `allowedOrigins :: [Text]` and the setting `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS` (key `management.allowed-origins`, comma-separated exact origins, empty by default).
- In `hanmoto-api/src/Hanmoto/Api/OpenApi.hs`, the security scheme name `shomeiBearer` and the `operationId` table. In `hanmoto-api/test/OpenApiTest.hs`, the literal served-path list and the exemption lists `cannotFailOperations` and `nonProblemErrorOperations`, by `operationId`. Every new route adds its path, its `operationId`, and any exemption with a reason.
- The Hurl workspace in `hurl-workbench.dhall`, with `tests/api/vars.env`, `tests/api/README.md` and the fragments `perimeter` and `publications`. Later plans add one fragment per resource family and register it the same way, marking it `Mutating` when it writes.

The new library dependencies are `aeson-pretty >=0.8 && <0.9` for the `hanmoto-openapi` executable. For `hanmoto-server`'s library and the new `hanmoto-server-boundary` suite they are `servant-server`, `wai`, `http-types` and, for tests only, `wai-extra`, `tasty` and `tasty-hunit`, all already in the resolved plan. Add no CORS library. The middleware is a few dozen lines and its behavior is pinned by the boundary tests.
