# Hanmoto (版元)

Hanmoto is the publication service for `mori://shinzui/kikan`. Agents and people use it to
publish HTML: architecture explainers, presentations, briefings, and other pages too dense for a
chat message. Each publication has a stable identity, immutable revisions, permissions checked by
Shomei and En, and revocable links for guests outside the organization.

Canonical identity: `mori://shinzui/hanmoto`.
Initial specification: `mori://shinzui/hanmoto/docs/initial-spec`, available locally as
[docs/initial-spec.md](docs/initial-spec.md).
Platform boundary: `mori://shinzui/kikan/docs/hanmoto-publication-boundary`.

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

Specification stage. The repository holds this charter, the
[initial specification](docs/initial-spec.md), and the Mori manifest. There are no packages,
API, storage, or deployment yet. Owner-local ExecPlans will be authored under `docs/plans/`
and coordinated by a MasterPlan under `docs/masterplans/`.

Kikan tracks the cross-service acceptance as
`mori://shinzui/kikan/okf/use-cases/concepts/UC-42` (publish and revise an agent-authored
explainer) and `mori://shinzui/kikan/okf/use-cases/concepts/UC-43` (share a publication with a
guest through a revocable link).
