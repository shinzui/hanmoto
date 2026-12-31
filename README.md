# Hanmoto (版元)

Hanmoto is the publication service for `mori://shinzui/kikan`. Agents and people use it to
publish HTML: architecture explainers, presentations, briefings, and other pages too dense for a
chat message. Each publication has a stable identity, immutable revisions, permissions checked by
Shomei and En, and revocable links for guests outside the organization.

Canonical identity: `mori://shinzui/hanmoto`.
Initial specification: `mori://shinzui/hanmoto/docs/initial-spec`, available locally as
[docs/initial-spec.md](docs/initial-spec.md).
Platform boundary: `mori://shinzui/kikan/docs/hanmoto-publication-boundary`.

See the [user documentation](docs/user/README.md) for publishing, sharing, and
operating Hanmoto. The [capability catalog](docs/capabilities/index.md) records
what is implemented and links to its verification evidence. Run
`nix develop -c just docs-check` to validate both bundles with the OKF CLI from
the development shell.

## Local development

Enter `nix develop` at the repository root. Start PostgreSQL and create the local
database in one shell.

```bash
process-compose --no-server -f process-compose.yaml up
```

In a second development shell, migrate the database and start the service.

```bash
export DATABASE_URL="$PG_CONNECTION_STRING"
cabal run hanmoto-migrate -- up
cabal run hanmoto-migrate -- verify
cabal run hanmoto-server
```

The service defaults to port 8080. Set `HTTP_PORT` to use another port. The
server's `--describe-config`, `--check-config`, and `--explain-config` flags
inspect configuration without starting the server. Run `just api-test` to
exercise both health routes, and `just openapi-check` to verify the checked-in schema.

## The name

A **hanmoto** (版元) was the publisher of Edo-period woodblock prints. Artists drew the designs,
carvers cut them into blocks, and the hanmoto kept those blocks, decided when to issue a new
printing, and controlled who received copies. A popular print could be reissued for years from the
same blocks, and a reissue with changes was a recognizably new edition, not a replacement for the
old one.

The service plays the same role:

| Hanmoto (版元) | Hanmoto the service |
|---|---|
| Keeps the carved blocks; they are not re-carved for each printing | Stores every revision immutably in content-addressed storage |
| Issues editions; earlier editions still exist | Moves a *current* pointer between revisions; older revisions stay addressable |
| Decides who receives prints | Owns publication permissions and guest share links, decided through En |
| Publishes the work of artists it does not employ | Publishes pages authored by agents and people; it does not author or judge content |

Within the service, the thing published is a **publication** and each immutable version is a
**revision**. The service deliberately does not call publications "artifacts": in the portfolio
that word already names every Mori-addressable thing (`mori://<ns>/<project>/<kind>/<key>`),
Kotei build outputs, and Nagare's Artifact Registry.

## What Hanmoto owns

- Publications, their revisions, the current-revision pointer, and labels.
- The bytes of each revision in Google Cloud Storage, addressed by digest.
- Publication roles, share links, and short-lived view grants.
- Serving revision content from an isolated content origin.
- Publication events for activity history and notifications.

What it does not own:

| Concern | Owner |
|---|---|
| Authentication, sessions, and machine tokens | `mori://shinzui/shomei` |
| Principals, teams, and agent ownership | `mori://shinzui/meibo` |
| Authorization decisions and the Kikan relationship schema | `mori://shinzui/en`, `mori://shinzui/kikan-en` |
| Projects, project-scoped URIs, and the project graph | `mori://shinzui/mori` |
| Buckets, workload identity, content domains, TLS, signing-key custody, and workloads | `mori://shinzui/nagare` |
| Conversations and comments on publications (later) | `mori://shinzui/danwa` |
| Activity history, notifications, presence, and analytics | `mori://shinzui/kawa`, `mori://shinzui/kizashi`, `mori://shinzui/kehai`, `mori://shinzui/kansoku` |

Hanmoto is not a static-site builder. Websites with build steps, custom domains, and preview
deployments stay on Nagare's static hosting. Hanmoto hosts many small, versioned, individually
permissioned pages, which is a different granularity from a site.

When the renderer is enabled, the management API serves an authorized WebP thumbnail for each captured revision. [Revision thumbnails](docs/user/publication-api.md#revision-thumbnails)

## Publish from the CLI

Install the CLI with `nix profile install .#hanmoto`. Add the profiles from your operator to `${XDG_CONFIG_HOME:-$HOME/.config}/hanmoto/config.yaml` and choose a default. Publish with `hanmoto publish report.html` or select a destination with `hanmoto --server staging publish report.html`. A browser-enabled profile opens personal sign-in. In Git, remember the publication and commit the binding so colleagues can publish later revisions. Run `hanmoto list --query TITLE` to find the ID of a publication you can see, for example one made in the browser, before adopting it with `--publication`. [Publishing guide](docs/user/publish-and-revise.md)

Run `hanmoto --version` to identify the installed version and build revision. Run `hanmoto help` to list the offline guides or `hanmoto help publish` to get started.

Run `hanmoto agent assist --debug` to preview the local publishing context. Omit `--debug` to send the context and your optional question to an interactive Claude Code session, or add `--provider codex` for Codex. See `hanmoto help agent` for settings and permissions.

## Standalone management

Run the Hanmoto migrations, load [the publication schema](config/publication.en)
in a private En instance, and enable `HANMOTO_MANAGEMENT_ENABLED=true`.
Set the Shomei origin, introspection client ID and secret, expected issuer and
audience, and agent scope using the `HANMOTO_SHOMEI_*` settings. Supply the En
origin and write credential through `HANMOTO_EN_URL` and `HANMOTO_EN_KEY`.
`hanmoto-server --help` shows the Settei schema and configuration diagnostics.

Bootstrap the first operator in En as a `person` with their verified Shomei
`user_…` ID, with `member` and `enroller` on `publication_policy:hanmoto`. That
operator enrolls other people with `hanmoto members add USER_ID` and verifies
them with `hanmoto members check USER_ID`.
[Manage deployment members](docs/user/operate-standalone.md#manage-deployment-members)

Provision a service backing user in En as an `agent` with ID `agent:user_…` and
the `member` relation. Grant `creator` to people and agents who start publications.
Give each publishing agent one `responsible_person` relationship to an active
member. Provisioned teams use `team:NAME` as the En object ID.

Configure `HANMOTO_STORAGE_ROOT`, `HANMOTO_VIEWER_BASE` and
`HANMOTO_CONTENT_DOMAIN`. Set the active `HANMOTO_VIEW_SIGNING_KEY_ID` and
point `HANMOTO_VIEW_SIGNING_KEY_FILE` to a protected file containing a raw
32-byte Ed25519 seed. Give the gateway the corresponding public verifier and
read-only access to the same storage. Serve the viewer and content on separate
registrable domains.

With GCS, set `HANMOTO_STORAGE_BACKEND=gcs`, `HANMOTO_STORAGE_BUCKET` and
`HANMOTO_UPLOAD_SIGNER` on the API. Use the workload service account email
that has permission to sign blobs as itself. Set `HANMOTO_GATEWAY_BUCKET`
on the gateway and give that workload read-only storage access. Both binaries
support `--deployment-contract-json` and `--check-config`.

On a Nagare context, `nagare/` declares the bucket, key set, database and
application. See [Deploy Hanmoto on Nagare](docs/user/deploy-on-nagare.md).

Set `HANMOTO_SHARE_BASE` to the dedicated guest origin and include it in
the gateway's allowed shell origins. Share lifetimes default to 7 days
and have a 90-day maximum. Override them with `HANMOTO_SHARE_DEFAULT_SECONDS`
and `HANMOTO_SHARE_MAX_SECONDS`. Create or revoke a link from the CLI.

```bash
hanmoto share create --publication PUB --external
hanmoto share revoke --publication PUB SHARE
```

The share URL is returned once. Reusing `--operation-key` recovers the
share ID so you can revoke a link whose original response was lost.
Use `--follow-current` only when the same link should show future revisions.

## Status

Hanmoto is a standalone service. People and agents use its API and CLI with Shomei
identity and En decisions. Kikan adds a front door and member viewer. Agent ownership can
optionally come from a Meibo directory; without one, Hanmoto records owners in En
([operator guide](docs/user/operate-standalone.md#take-agents-owners-from-meibo-optional)).

Labs serves `hanmoto-00007` from source `ff45433f0cb9`. The rollout verified
personal CLI publishing and an ordinary Viewer's access to the authored
document in Chromium and WebKit. [Labs acceptance record](docs/acceptance/2026-12-04-multi-server-publishing.md)

The local service has PostgreSQL-backed revision history, verified filesystem and GCS
storage adapters, management HTTP and CLI acceptance tests, and a signed content gateway
and standalone viewer tested in Chromium. The packaged standalone service passed
publish and view checks with real Shomei and En in a disposable deployment.
Use a Shomei build that includes the session-kind introspection contract in
`mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1`.
The Kikan integration also needs its publication proof contract and the Meibo
accountable-owner lookup. The
[bootstrap MasterPlan](docs/masterplans/1-bootstrap-the-hanmoto-publication-service.md)
tracks the publication and deployment milestones for the [initial specification](docs/initial-spec.md).

Kikan tracks the cross-service acceptance as
`mori://shinzui/kikan/okf/use-cases/concepts/UC-42` (publish and revise an agent-authored
explainer) and `mori://shinzui/kikan/okf/use-cases/concepts/UC-43` (share a publication with a
guest through a revocable link).
