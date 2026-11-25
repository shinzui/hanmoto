# Hanmoto (版元)

Hanmoto is the publication service for `mori://shinzui/kikan`. Agents and people use it to
publish HTML: architecture explainers, presentations, briefings, and other pages too dense for a
chat message. Each publication has a stable identity, immutable revisions, permissions checked by
Shomei and En, and revocable links for guests outside the organization.

Canonical identity: `mori://shinzui/hanmoto`.
Initial specification: `mori://shinzui/hanmoto/docs/initial-spec`, available locally as
[docs/initial-spec.md](docs/initial-spec.md).
Platform boundary: `mori://shinzui/kikan/docs/hanmoto-publication-boundary`.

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

## Status

Hanmoto is a standalone service. People and agents use its API and CLI with Shomei
identity and En decisions. Kikan adds a front door and member viewer, and supplies
directory-backed principals and agent ownership through Meibo.

The local service has PostgreSQL-backed revision history, verified filesystem and GCS
storage adapters, management HTTP and CLI acceptance tests, and a signed content gateway
and standalone viewer tested in Chromium. The standalone En schema and adapter pass
against a disposable En deployment. The production binding waits on verified session
kind from Shomei under `mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1`.
The Kikan integration also needs its publication proof contract and the Meibo
accountable-owner lookup. The
[bootstrap MasterPlan](docs/masterplans/1-bootstrap-the-hanmoto-publication-service.md)
tracks the publication and deployment milestones for the [initial specification](docs/initial-spec.md).

Kikan tracks the cross-service acceptance as
`mori://shinzui/kikan/okf/use-cases/concepts/UC-42` (publish and revise an agent-authored
explainer) and `mori://shinzui/kikan/okf/use-cases/concepts/UC-43` (share a publication with a
guest through a revocable link).
