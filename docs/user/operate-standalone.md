---
type: Runbook
title: "Operate standalone Hanmoto"
description: "Configure and verify the standalone API, viewer, and content gateway with Shomei and En."
docId: DOC-2
tags: ["operations", "deployment", "configuration"]
timestamp: 2026-11-29T21:29:42Z
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
---

# Operate standalone Hanmoto

## Prepare identity and storage

Use a Shomei build with session-kind introspection from `mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1` and load the [publication schema](../../config/publication.en) in a private En instance. Give the API a confidential Shomei introspection credential and an En credential that can read and write relationships. Provision each person as a `person` with their Shomei `user_…` ID. Provision each agent as an `agent` with ID `agent:user_…`, using the verified backing user ID. Set `member` on `publication_policy:hanmoto` and grant `creator` to principals who may start new publications. Give a publishing agent one `responsible_person` relationship to an active person. To let a principal associate publications with a Mori project, grant `publisher` on the `project` object whose ID is the canonical namespace and name, such as `project:shinzui/kikan` for `mori://shinzui/kikan`. Grant Mori's service principal `indexer` on `publication_policy:hanmoto` so it can read the association feed; give it no other relation. Load the updated schema before deploying a build that checks `can_publish_into` or `can_index`.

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

## Count artifact deliveries in Kansoku

Collection is disabled by default. To enable it, issue a write key (`ksk_w_…`)
and a separate service token (`ksk_s_…`) in the same Kansoku account. Give only
the write key to the gateway process. Keep the service token in the operator's
environment for queries. See
`mori://shinzui/kansoku/okf/guides/concepts/DOC-11` and
`mori://shinzui/kansoku/okf/guides/concepts/DOC-10`.

| Gateway setting | Value |
| --- | --- |
| `HANMOTO_KANSOKU_URL` | The collector HTTPS origin. |
| `HANMOTO_KANSOKU_WRITE_KEY` | The account's ingest-only key from its dedicated secret. |
| `HANMOTO_KANSOKU_VIEWER_ORIGIN` | The canonical viewer HTTPS origin used in reported links. |

Supply all three settings and restart the gateway. Use origins without user
information, paths, trailing slashes, queries or fragments. The gateway must
trust the collector's TLS certificate. Run `hanmoto-gateway --check-config` to
validate the settings without contacting Kansoku. To disable collection, unset
all three and restart. Revoke the dedicated write key when retiring the integration.

A view is one authorized HTML entry GET that the gateway finished streaming.
Already-published revisions count on their next qualifying delivery. Reloads
that reach the gateway and authorized crawlers can count again. Browser cache
hits with no network request, redirects, assets, and interrupted deliveries add
zero. These are delivery counts. They measure neither unique readers nor reading
time. Events contain a pinned viewer URL with publication and revision IDs.
They carry no reader identity or bearer grant.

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
token and group by the pinned path.

```bash
curl --fail --silent --show-error --get "$KANSOKU_URL/metrics/page-views" \
  -H "Authorization: Bearer $KANSOKU_SERVICE_TOKEN" \
  --data-urlencode "from=$FROM" --data-urlencode "to=$TO" \
  --data-urlencode 'filter=source_service:eq:hanmoto' \
  --data-urlencode "filter=host:eq:$VIEWER_HOST" \
  --data-urlencode 'groupBy=route' --data-urlencode 'timeGrain=day' > views.json
```

The response has `metric=page_views`. Add `points[].value` across the selected
days for each exact `group.route`. To get the publication total, sum only routes
whose publication path segment exactly equals `PUBLICATION_ID`.

```bash
jq --arg publication "$PUBLICATION_ID" '
  [.points[]
    | select(.group.route | split("/") as $path
        | ($path | length) == 5 and $path[1] == "publications"
          and $path[2] == $publication and $path[3] == "revisions")
    | .value] | add // 0
' views.json
```

For a disposable check, supply the Shomei and En binaries from the Verify
section, a trusted HTTPS Kansoku instance with its writer running, and an empty
test account. Set `KANSOKU_URL`, `KANSOKU_WRITE_KEY` and
`KANSOKU_SERVICE_TOKEN`. Set `KANSOKU_CA_FILE` to the fixture CA bundle if the
instance uses a private CA. The certificate should name the collector's DNS host.
Run `just artifact-analytics-test`. It publishes two revisions of one artifact
and a second artifact before enabling collection.

| Fixture revision | Deliveries |
| --- | ---: |
| First artifact, current revision | 2 |
| First artifact, earlier pinned revision | 1 |
| Second artifact | 1 |

The publication totals are 3 and 1. The fixture also verifies that authorized
reads succeed during a collector outage and after the gateway returns to
disabled operation.

## Publish integration events

Integrations read facts from `GET /v1/events` without any broker. Grant their principal `event_reader` on `publication_policy:hanmoto` and nothing else. Facts are kept until you set `HANMOTO_EVENTS_RETENTION_DAYS` on the API, which then deletes older facts every hour, except facts the Kafka worker has not yet relayed.

To also publish to Kafka, run `hanmoto-worker` beside the API. It relays facts into the integration outbox and publishes them; without it, nothing is written to the outbox. Set `DATABASE_URL` to the API's database and `HANMOTO_KAFKA_BROKERS` to a comma-separated list of Kafka-compatible brokers, such as a Nagare Redpanda broker. `HANMOTO_EVENTS_TOPIC_PREFIX` defaults to empty, which publishes to `hanmoto.publications.v1`. Use `--deployment-contract-json` for the full contract. While the worker is stopped, facts wait in the fact log and resume from the worker's checkpoint. Rows that fail 10 times are kept as `dead` for review with the Keiro operations console.

## Deployment administrators

Provision the administrator’s Shomei subject as a member of
`publication_policy:hanmoto`. Grant administrative authority in the En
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

## Verify

Run each role's `--check-config` with its intended environment, then confirm the API's readiness after migration. Verify a publish, a viewer load, and a guest redemption through the deployed routes.

For a disposable filesystem test from the repository root, set `SHOMEI_SERVER`, `SHOMEI_ADMIN`, `EN_SERVER`, and `EN_MIGRATE` to the provider binary paths and run `just share-test`. Set `HANMOTO_PLAYWRIGHT_MODULE` to the local Playwright `index.mjs` to include the guest browser flow. The runner uses temporary databases and service credentials.

With the same provider binaries set, run `just interface-test` to verify the person and administrator Hurl journeys and the Chromium management upload and CORS checks. The recipe installs the pinned Playwright package and its Chromium shell.

The disposable run verifies the packaged flows with real Shomei and En. The GCS adapter and IAM signing request have fixture evidence. Live keyless upload and workload permissions remain deployment gates. [Standalone acceptance runner](../../tests/acceptance/standalone-management.py) · [Deployment plan](../plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md)
