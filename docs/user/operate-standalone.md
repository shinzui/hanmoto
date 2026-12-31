---
type: Runbook
title: "Operate standalone Hanmoto"
description: "Configure and verify the standalone API, viewer, and content gateway with Shomei and En."
docId: DOC-2
tags: ["operations", "deployment", "configuration"]
timestamp: 2026-12-31T01:41:00Z
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
---

# Operate standalone Hanmoto

## Prepare identity and storage

Use a Shomei build with session-kind introspection from `mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1` and load the [publication schema](../../config/publication.en) in a private En instance. Give the API a confidential Shomei introspection credential and an En credential that can read and write relationships. En knows each person as a `person` with their Shomei `user_…` ID. Bootstrap the first operator once in En: write `member` and either `enroller` or `administrator` on `publication_policy:hanmoto` for their ID. That operator then enrolls everyone else [with the CLI](#manage-deployment-members). Provision each agent in En as an `agent` with ID `agent:user_…`, using the verified backing user ID, and set `member` on `publication_policy:hanmoto` for it. Grant `creator` there to principals who may start new publications. Give a publishing agent one `responsible_person` relationship to an active person. To let a principal associate publications with a Mori project, grant `publisher` on the `project` object whose ID is the canonical namespace and name, such as `project:shinzui/kikan` for `mori://shinzui/kikan`. Grant Mori's service principal `indexer` on `publication_policy:hanmoto` so it can read the association feed; give it no other relation. Load the updated schema before deploying a build that checks `can_publish_into`, checks `can_index`, serves collections or enrolls members.

Set `DATABASE_URL` and apply migrations before enabling management traffic.

```bash
hanmoto-migrate up
hanmoto-migrate verify
```

## Configure the API and gateway

Use `--deployment-contract-json` on `hanmoto-server` and `hanmoto-gateway` to obtain each executable's environment contract. Set `HANMOTO_MANAGEMENT_ENABLED=true` on the API. Set the Shomei origin, introspection client credentials, expected issuer and audience, and agent scope through the `HANMOTO_SHOMEI_*` settings. Set `HANMOTO_EN_URL` and `HANMOTO_EN_KEY` for En. Set `HANMOTO_MORI_URL`, and `HANMOTO_MORI_TOKEN` when the Mori API requires a bearer token, to let callers associate publications with Mori projects. Without them, publishing works and association requests fail with `reference_unavailable`.

| Storage | API | Gateway |
| --- | --- | --- |
| Filesystem | `HANMOTO_STORAGE_ROOT` | `HANMOTO_GATEWAY_FS_ROOT` points to the same storage with read-only access. |
| GCS | `HANMOTO_STORAGE_BACKEND=gcs`, `HANMOTO_STORAGE_BUCKET`, and `HANMOTO_UPLOAD_SIGNER` identify the bucket and the API service account. | `HANMOTO_GATEWAY_BUCKET` names the same bucket. The gateway uses its own read-only workload identity. |

On a Nagare context the platform supplies the bucket, the credentials and a rotating key set. See [Deploy Hanmoto on Nagare](deploy-on-nagare.md).

Use Application Default Credentials for GCS. A workload identity federation credential configuration with a file-sourced token is supported. The API service account needs object read/write access and permission to call IAM `signBlob` on itself. Configure the API with `HANMOTO_VIEW_SIGNING_KEY_ID` and `HANMOTO_VIEW_SIGNING_KEY_FILE`. The file holds the raw 32-byte Ed25519 seed. Give the gateway `HANMOTO_VIEW_VERIFY_KEYS_FILE`, a JSON array of pairs containing key IDs and unpadded base64url Ed25519 public keys. During rotation, deploy the new public key before switching the API signer. Keep the previous public key through the longest outstanding grant.

Set `HANMOTO_VIEWER_BASE` and, for guest links, `HANMOTO_SHARE_BASE`. Set `HANMOTO_CONTENT_DOMAIN` on both workloads. Use a separate registrable domain for content and include the exact HTTPS viewer and share origins in `HANMOTO_SHELL_ORIGINS` on the gateway. Route wildcard publication hosts to the gateway and preserve the original Host header. Configure access logs to redact guest tokens and view grants in request paths.

Set `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS` on the API to a comma-separated
list of exact browser UI origins, including the scheme and any non-default
port. An empty list disables cross-origin management requests. Nagare sets
the same variable through `HANMOTO_NAGARE_UI_ORIGINS`.
[Interface guide](build-a-management-interface.md) · [Nagare runbook](deploy-on-nagare.md)

## Render revision thumbnails

On Linux, run `hanmoto-renderer` from the shared image with its Chromium sandbox
and private network and process namespaces enabled. Run
`hanmoto-renderer --capture-self-test` in the target runtime before serving
publications. The test requires no storage or application credentials.

Set `HANMOTO_RENDERER_TOKEN` to the same unpadded base64url value for 32 random
bytes in the API and renderer. Set `HANMOTO_RENDERER_URL` in the API to the
renderer origin on your private network. Supply both API settings together.
The renderer listens on `HANMOTO_RENDERER_PORT` (8082 by default) and runs one
capture at a time unless `HANMOTO_RENDERER_CONCURRENCY` is set.

Configure exactly one renderer storage source. Use `HANMOTO_RENDERER_FS_ROOT`
for a local directory, `HANMOTO_RENDERER_BUCKET` for a private Google Cloud
Storage bucket, or the Nagare publications bucket binding. Give the renderer
read-only access. The shared image configures absolute paths for Node, the
namespace launcher, the capture script, Playwright and Chromium.

The API queues new revisions even while rendering is disabled. It continues
to serve ready thumbnails and retry object cleanup after withdrawal or
erasure. See the [thumbnail response contract](publication-api.md#revision-thumbnails).

## Count artifact deliveries in Kansoku

Analytics export is disabled by default. Issue an ingest-only write key (`ksk_w_…`)
for the gateway and a service token (`ksk_s_…`) for metrics queries in the
same Kansoku account. Keep the service token in the operator's environment.
Provision a separate policy reader token for the API and the gateway using
32 random bytes encoded as unpadded base64url. The API accepts it only for
reading the current preference on its workload endpoint.

```bash
openssl rand -base64 32 | tr '+/' '\055_' | tr -d '=\n'
```

See
`mori://shinzui/kansoku/okf/guides/concepts/DOC-11` and
`mori://shinzui/kansoku/okf/guides/concepts/DOC-10`.

| Gateway setting | Value |
| --- | --- |
| `HANMOTO_KANSOKU_URL` | The collector HTTPS origin. |
| `HANMOTO_KANSOKU_WRITE_KEY` | The account's ingest-only key from its dedicated secret. |
| `HANMOTO_KANSOKU_VIEWER_ORIGIN` | The canonical viewer HTTPS origin used in reported links. |
| `HANMOTO_ANALYTICS_MANAGEMENT_ORIGIN` | The management HTTPS origin accepting the gateway's policy reads. |
| `HANMOTO_ANALYTICS_POLICY_TOKEN` | The policy reader token. Set the same secret on the API and gateway. |

Apply the Hanmoto database migration and deploy the Kansoku catalog with
`page_view` v2 first. Verify both versions at the collector's `GET /v1/schemas`.
Keep export disabled while rolling out the API and gateway. Configure the
policy reader on the API and deploy all gateways with publication policy
enforcement before enabling analytics export or presenting the toggle to managers.

Supply all five gateway settings together. Use HTTPS origins without user
information, paths, trailing slashes, queries or fragments. The gateway must
trust both services' TLS certificates. Run `hanmoto-gateway --check-config`
to validate the settings. To disable analytics export, clear all five gateway
settings and restart the gateway. Do this before rolling back to a gateway
that predates the policy check. Revoke the dedicated credentials when retiring
the integration.

A view is one authorized HTML entry GET that the gateway finished streaming.
Already-published revisions count on their next qualifying delivery. Reloads
that reach the gateway and authorized crawlers can count again. Browser cache
hits with no network request, redirects, assets, and interrupted deliveries add
zero. These are delivery counts. They measure neither unique readers nor reading
time. Hanmoto sends `page_view` v2 with a pinned URL and string properties `publication`
and `revision`. The URL remains in both the top-level event and `properties.url`.
The event carries no reader identity or bearer grant.

A publication manager can set `analyticsEnabled` to `false` through the
[publication API](publication-api.md#publication-analytics). Content delivery
continues, including with existing grants. Before each attempt, the background
sender makes a fresh policy lookup with a one-second deadline within the
total delivery budget. It drops a view when policy is disabled, missing, or
unavailable. One successful lookup authorizes one immediate attempt. A
collector can still acknowledge an attempt that was in flight when the policy
changed.

After an enable, PostgreSQL records a confirmation using its own clock.
The gateway compares the reported enabled duration with elapsed monotonic
time since streaming began. Deliveries that began near the transition can
be dropped if the sender cannot establish their order. The gateway's UTC
completion timestamp still supplies the event time. Keep the PostgreSQL
clock stable across confirmation, reads and failover, since forward wall-clock
steps would overstate the confirmed duration.

The gateway queues up to 256 deliveries and drops new ones at capacity. The
sender makes up to three attempts per event, with a two-second deadline per
attempt and a 30-second total age budget from queue admission. Retry delays
start at 250 and 500 milliseconds. A longer `Retry-After` must fit within the
age budget. A restart discards the remaining queue.
At most once per minute, the gateway reports aggregate `queued`, `sent`,
`dropped` and `failed` counts for intervals with activity. Dropped and failed
deliveries have no backfill. Previously accepted events follow the Kansoku
account's retention settings. Withdrawing or erasing a publication in Hanmoto
does not delete analytics in Kansoku.

From an operator shell, set `FROM` and `TO` to UTC dates for the half-open
reporting window and `VIEWER_HOST` to the viewer hostname. Query with the service
token. Use `groupBy=prop:publication` for publication totals or filter by one
publication and group by its revision IDs.

```bash
PUBLICATION_FILTER="$(jq -cn --arg id "$PUBLICATION_ID" \
  '{dimension:"prop:publication",op:"eq",value:$id}')"
curl --fail --silent --show-error --get "$KANSOKU_URL/metrics/page-views" \
  -H "Authorization: Bearer $KANSOKU_SERVICE_TOKEN" \
  --data-urlencode "from=$FROM" --data-urlencode "to=$TO" \
  --data-urlencode 'filter=source_service:eq:hanmoto' \
  --data-urlencode "filter=host:eq:$VIEWER_HOST" \
  --data-urlencode "filter=$PUBLICATION_FILTER" \
  --data-urlencode 'groupBy=prop:revision' --data-urlencode 'timeGrain=none'
```

The response has `metric=page_views`, revision IDs in
`points[].group["prop:revision"]` and counts in `points[].value`.
Historical v1 events can appear in a null property group. Use `groupBy=route`
for reports that combine old and new events by pinned viewer paths.

For a disposable check, supply the Shomei and En binaries from the Verify
section, a trusted HTTPS Kansoku instance with its writer running, and an empty
test account. Set `KANSOKU_URL`, `KANSOKU_WRITE_KEY` and
`KANSOKU_SERVICE_TOKEN`. Set `KANSOKU_CA_FILE` to the fixture CA bundle if the
instance uses a private CA. The certificate should name the collector's DNS host.
Run `just artifact-analytics-test`. It publishes two revisions of publication A
and one revision of publication B. It verifies that existing member and guest
grants still serve A after opt-out, that B continues to count, and that a fresh
read of A counts after it is re-enabled.

| Fixture revision | Final deliveries |
| --- | ---: |
| A, current revision | 3 |
| A, earlier pinned revision | 1 |
| B, current revision | 2 |

The final publication totals are 4 and 2. An outage and a disabled gateway
restart both preserve content delivery and these totals.

## Take agents' owners from Meibo (optional)

Hanmoto needs no directory. By default an agent's publication owner is its single `responsible_person` in En, and nothing else is required. A deployment that already runs Meibo, a directory of people, teams and agents, can let Meibo name agents' owners instead. Leave every `HANMOTO_MEIBO_*` setting unset to keep the En path: Hanmoto then makes no Meibo request.

To turn it on, set `HANMOTO_MEIBO_OWNERS_ENABLED=true` with:
- `HANMOTO_MEIBO_URL`, Meibo's API origin;
- `HANMOTO_MEIBO_CLIENT_ID` and `HANMOTO_MEIBO_CLIENT_SECRET`, a Shomei service account with `meibo:read`. Its subject must be linked to a Meibo `service` principal that is an explicit member of the organization;
- `HANMOTO_MEIBO_ORGANIZATION` and `HANMOTO_MEIBO_DATASTORE`, the organization whose owner reads Hanmoto trusts and the datastore they must come from;
- `HANMOTO_MEIBO_AGENTS`, which agents take their owner from Meibo: `all`, or the comma-separated Shomei user IDs of some agents. `HANMOTO_MEIBO_PILOT_AGENTS` is the deprecated spelling of a list; set one or the other.

On Nagare, set the `HANMOTO_NAGARE_MEIBO_*` settings that [`nagare/Config.hs`](../../nagare/Config.hs) lists, and store the client secret with `nagarectl secret set hanmoto HANMOTO_MEIBO_CLIENT_SECRET`.

When an agent in scope makes a request, Hanmoto resolves the agent through `GET /v1/principals/by-credential/{sub}` and reads `GET /v1/organizations/{org}/agents/{agent}/owner`. It accepts the owner only when all of these hold:
- the agent is active;
- the owner is assigned, active and an explicit organization member;
- the answer names the configured organization and datastore;
- the directory revision is no older than one Hanmoto has already accepted.

The owner is then mapped to Hanmoto's own subjects:
- **A person owner** becomes `person:<Shomei user ID>` through `GET /v1/principals/{id}/credential`. The person must already have access to this deployment, as any owner must. [Enroll them with the CLI](#manage-deployment-members) if they do not.
- **A team owner** becomes the members of `team:team:meibo-<team id>`. Hanmoto writes into its tenant the active, Shomei-linked people and agents of the team's flattened roster (`?expand=true`), and resyncs every mirrored team every 30 seconds. Link the team to the policy once with `publication_policy:hanmoto#team@team:team:meibo-<team id>`. That link also lets the team's members use Hanmoto, once En has loaded a schema with `team_access`. See [Roll out the membership schema](#roll-out-the-membership-schema).

The agent still needs `member` and `creator` on the policy. It needs no `responsible_person`. If Meibo refuses the read, or any condition fails, the agent has no owner and creating a publication answers 403 `owner_required`. An agent in scope never falls back to En. If Meibo cannot be reached, creating a publication answers 503, and the agent's other requests keep working. With a list, agents not in it keep the En path.

## Publish integration events

Integrations read facts from `GET /v1/events` without any broker. Grant their principal `event_reader` on `publication_policy:hanmoto` and nothing else. Facts are kept until you set `HANMOTO_EVENTS_RETENTION_DAYS` on the API, which then deletes older facts every hour, except facts the Kafka worker has not yet relayed.

To also publish to Kafka, run `hanmoto-worker` beside the API. It relays facts into the integration outbox and publishes them; without it, nothing is written to the outbox. Set `DATABASE_URL` to the API's database and `HANMOTO_KAFKA_BROKERS` to a comma-separated list of Kafka-compatible brokers, such as a Nagare Redpanda broker. `HANMOTO_EVENTS_TOPIC_PREFIX` defaults to empty, which publishes to `hanmoto.publications.v1`. Use `--deployment-contract-json` for the full contract. While the worker is stopped, facts wait in the fact log and resume from the worker's checkpoint. Rows that fail 10 times are kept as `dead` for review with the Keiro operations console.

## Manage deployment members

Hanmoto serves people who are members of the deployment or who belong to a
team linked to it. Enroll people with the CLI and your own sign-in. You need
`enroller` or `administrator` on `publication_policy:hanmoto`. The server
writes the membership through En, so the CLI needs no En key.

Verify each person's Shomei ID first. Hanmoto checks only that an ID has the
form `user_` followed by 26 characters. It does not ask Shomei whether the
account exists, and enrolling a wrong ID gives access to whoever holds it.
The ID is the `sub` claim of the person's own tokens. Shomei returns it from
`GET /oauth/userinfo` for the access token presented, which also works for a
person who cannot sign in to Hanmoto yet. The route needs Shomei's OpenID
Connect provider to be enabled. Ask them to send you the `sub` from
that response over a channel you trust. See the project-relative path
`docs/user/oidc.md` in `mori://shinzui/shomei` (artifact URI pending).

```bash
curl --fail --silent --show-error -H "Authorization: Bearer $SHOMEI_TOKEN" \
  "$SHOMEI_ISSUER/oauth/userinfo"
```

Enroll up to 100 people in one command, then check anyone.

```bash
hanmoto --server staging members add USER_ID USER_ID
hanmoto --server staging members check USER_ID
```

| Outcome of `members add` | Meaning |
| --- | --- |
| `enrolled` | The person now has a direct membership. This includes a person who had access only through a team. |
| `already_member` | The person already had a direct membership. |
| `invalid` | The value is not a person's Shomei ID. Nothing was written for it, and the command exits with status 1. |

`members check` reports `access`, the same decision sign-in makes, and its
basis. `direct` is the person's own membership and `viaTeam` is a linked team.
The command exits with status 0 even when `access` is `false`.

Membership lets a person sign in and hold roles. It does not let them create
publications, open one or enroll others. The API logs each enrollment to
standard error with the caller and the new IDs.

If `members add` fails or its response is lost, run it again. A person never
gets a second membership. To undo a mistaken enrollment, submit the same
relationship to En under `deletes`. The person keeps access while a linked
team still includes them.

```json
{
  "object": {"objectType": "publication_policy", "objectId": "hanmoto"},
  "relation": "member",
  "subject": {"kind": "id", "objectType": "person", "objectId": "<Shomei subject>"}
}
```

Let another operator enroll people without making them an administrator by
adding this relationship under `tuples` in an En relationship write. Only a
person can hold it. Revoke it by submitting it under `deletes`.

```json
{
  "object": {"objectType": "publication_policy", "objectId": "hanmoto"},
  "relation": "enroller",
  "subject": {"kind": "id", "objectType": "person", "objectId": "<Shomei subject>"}
}
```

## Deployment administrators

[Enroll the administrator](#manage-deployment-members) as a member of the
deployment. Grant administrative authority in the En
tenant by adding this relationship under `tuples` in the relationship write.

```json
{
  "object": {"objectType": "publication_policy", "objectId": "hanmoto"},
  "relation": "administrator",
  "subject": {"kind": "id", "objectType": "person", "objectId": "<Shomei subject>"}
}
```

Revoke the grant by submitting the same relationship under `deletes`.
For a team, use a `team#administrator_member` userset and provision its person
members in En. Load the updated standalone En schema before deploying a Hanmoto
build that writes policy links. On startup the standalone service fills in
missing links for existing publications.

## Roll out the collection schema

1. Set `EN_DATABASE_URL` for the deployment and run
   `en-server check-schema config/publication.en`. Expect exit status 0.
   The schema adds the collection object, a publication relation and six
   permission extensions. Resolve any incompatibilities before continuing.
2. Install the checked schema and reload En with `SIGHUP` or restart it.
   Drain old writers, apply migrations through 0021 and deploy Hanmoto.
3. Verify collection creation, listing and inherited access. With the
   previous En schema the local rollout probe observed 200 for publication
   creation, listing and detail. Collection creation and listing returned
   503 `authorization_unavailable`. Detail for the uncommitted collection
   returned 404 `collection_unavailable`.

Use Hanmoto to change membership. PostgreSQL enforces one collection per
publication. En accepts additional relationships. A second link written
directly into En can grant access that Hanmoto’s membership view cannot show.

After an outage, restore En and database access. The server scans every
30 seconds for unfinished membership changes, interrupted collection
deletions and pending unlinks after committed publication erasures. A
pending move blocks deletion at either end. A reserved deletion blocks new
moves and erasures. Retry the original operation with its original key.
Before rolling back, stop writes, let pending changes and unlink jobs drain
and keep a reader that understands the new journal results and activity.
Retain the additive migrations.

## Roll out the membership schema

This schema adds the `enroller` relation and lets the members of a linked
team sign in. Load it into En before deploying the Hanmoto server that
enrolls members.

1. Review the teams already linked to the policy. Loading the schema admits
   every person and agent on them. Query En's `POST /v1/relationships/query`
   with the filter below and remove any link that should not grant access.

   ```json
   {
     "consistency": {"mode": "fullyConsistent"},
     "filter": {"objectType": "publication_policy", "objectId": "hanmoto", "relation": "team"}
   }
   ```

2. Set `EN_DATABASE_URL` for the deployment and run
   `en-server check-schema config/publication.en`. Add `--tenant NAME` when
   that En hosts several tenants. Expect exit status 0.
3. Install the checked schema and reload En with `SIGHUP` or restart it.
4. Deploy Hanmoto.
5. Grant `enroller` to the operators who enroll people. Administrators can
   already enroll. Verify with `members check` on your own ID.

While En still has the previous schema, sign-in and publishing keep working
and both member commands fail with 503 `authorization_unavailable`. Nothing
is written. The same error on every attempt after the schema is loaded can
mean that `EN_MAX_BATCH_SIZE` is too low. A full enrollment checks 300 pairs
in one batch, so keep it at 300 or more. En's default is 1000.

Before returning to the previous schema, delete the `enroller` relationships.
Memberships written by enrollment stay valid.

## Set up personal CLI publishing

Register a dedicated public OAuth client on the deployment's Shomei issuer using its documented administration procedure. Choose a fixed loopback callback with an explicit port and path. The registered URI must match the distributed profile exactly.

```bash
shomei-admin oauth-clients create --display-name "Hanmoto CLI" --type public \
  --redirect-uri http://127.0.0.1:18765/callback --scope openid
```

Give users the management endpoint, Shomei issuer, returned public client ID and registered callback. Keep the viewer's confidential client credentials on the service. [Enroll your team's people](#manage-deployment-members), grant `creator` to publishers who need to start publications, and grant `Viewer` on each publication to its readers. Confirm that the configured viewer base is reachable in an ordinary browser. The viewer origin can differ from the management endpoint. [Shomei interactive sessions](mori://shinzui/shomei/okf/adrs/concepts/ADR-1) · [Engineer publishing guide](publish-and-revise.md)

Ask a publisher to send the pinned URL printed under `viewerUrl` to an authorized reader. Verify the authored content and its assets in that reader's browser. The browser upload form is at `/manage/new` under the viewer base.

## Verify

Run each role's `--check-config` with its intended environment, then confirm the API's readiness after migration. Verify a publish, a viewer load, and a guest redemption through the deployed routes.

For a disposable filesystem test from the repository root, set `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER`, and `EN_MIGRATE` to the provider binary paths and run `just share-test`. Set `HANMOTO_PLAYWRIGHT_MODULE` to the local Playwright `index.mjs` to include the guest browser flow. The runner uses temporary databases and service credentials.

With the same provider binaries set, run `just membership-test` to enroll and check people on two deployments and probe an En on the previous schema. It takes under a minute.

Run `just interface-test` with those binaries to verify the person, administrator and collection Hurl journeys, the collection CLI and schema-order checks and the Chromium management upload and CORS checks. The recipe installs the pinned Playwright package and its Chromium shell.

The disposable run verifies the packaged flows with real Shomei and En. The GCS adapter and IAM signing request have fixture evidence. Live keyless upload and workload permissions remain deployment gates. [Standalone acceptance runner](../../tests/acceptance/standalone-management.py) · [Deployment plan](../plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md)
