---
type: Runbook
title: "Deploy Hanmoto on Nagare"
description: "Provision the bucket, key set and database, publish the image, and deploy the API, content gateway and migration hook on a Nagare cloud context."
docId: DOC-6
tags: ["operations", "deployment", "nagare"]
timestamp: 2026-12-26T00:40:00Z
generated:
  by: claude-code/claude-fable-5-2
  at: "2026-11-26T14:50:00Z"
---

# Deploy Hanmoto on Nagare

The declarations in [`nagare/`](../../nagare/Config.hs) describe Hanmoto to mori://shinzui/nagare. They need Nagare 0.29.0 or later and a direct cloud context. Hanmoto stores publications in GCS, and a local Nagare context binds an S3 store, which the API and the gateway refuse at startup.

| Workload | Kind | Bucket | Key set | Database | Application secrets |
| --- | --- | --- | --- | --- | --- |
| `hanmoto` | web Service | reads, writes and signs upload URLs | signs | runtime user, from its Secret | inherited |
| `hanmoto-gateway` | Worker with a content route | reads | verifies | none | none |
| `hanmoto-renderer` (optional) | internal Worker | reads | none | none | dedicated renderer token |
| `hanmoto-migrate` | release hook | none | none | migration user | none |

## Prepare the context

The context lists a content domain in `NAGARE_CONTENT_DOMAINS` and sets `NAGARE_PROJECT_NUMBER`. The content domain is a registrable domain separate from the base domain. Delegate it and wait until `nagarectl domains check` reports `delegation: matches`. See mori://shinzui/nagare/okf/user-documentation/concepts/DOC-46.

Deploy Shomei and a private En instance first, as [Operate standalone Hanmoto](operate-standalone.md) describes. Create or choose an accepted PostgreSQL server for app databases.

## Enable member sign-in

Register a separate confidential Shomei client for scope `openid` with the
exact HTTPS callback `https://<viewer-host>/auth/callback`. Set
`HANMOTO_NAGARE_BROWSER_CLIENT_ID` before rendering the app and set
`HANMOTO_NAGARE_SHOMEI_ISSUER` to the HTTPS issuer advertised by Shomei.
Configure `HANMOTO_BROWSER_CLIENT_SECRET` and `HANMOTO_BROWSER_SESSION_KEY` as
secrets on the Hanmoto API service. Generate the session key with
`openssl rand -base64 32` and use the same value across API replicas. The
private introspection credential stays separate.

The release hook runs the browser-session migration. Key rotation makes
existing browser sessions unreadable and requires members to sign in again.
Roll all API replicas onto the new key together. Removing the browser client ID
from the rendered configuration disables member sign-in. Publication IDs and
paths are stable across that change.

## Enable artifact analytics

Follow the [standalone analytics runbook](operate-standalone.md#count-artifact-deliveries-in-kansoku)
to issue the Kansoku credentials, generate a policy reader token and verify
that the collector serves `page_view` v2. Provision two dedicated Kubernetes
Secrets in the application namespace. The ingest Secret contains
`HANMOTO_KANSOKU_WRITE_KEY`. The policy Secret contains
`HANMOTO_ANALYTICS_POLICY_TOKEN`. Record both as accepted runtime dependencies
and use one `--env-secret-resource RESOURCE-ID` for each in the application
review alongside the database runtime credential.
See `mori://shinzui/nagare/okf/user-documentation/concepts/DOC-13`.

```bash
export HANMOTO_NAGARE_KANSOKU_URL=https://analytics.example.org
export HANMOTO_NAGARE_KANSOKU_SECRET=hanmoto-analytics-ingest
export HANMOTO_NAGARE_ANALYTICS_POLICY_SECRET=hanmoto-analytics-policy
```

The renderer uses the HTTPS viewer host as both the management origin for
policy reads and the origin in reported URLs. The API and gateway share the
policy reader Secret. The gateway alone receives the ingest Secret. Keep the
Kansoku query token in the operator's environment.

Roll out the updated Hanmoto workloads with all three variables unset while
the release hook applies the database migration. Once all active gateways
support publication preferences and Kansoku serves v2, apply a review with
the variables set. To disable analytics export or prepare for a rollback, unset
all three and apply a new review.

## Enable revision thumbnails

Use the shared Linux image. Run `hanmoto-renderer --capture-self-test` in a
diagnostic pod under the intended renderer identity, resource limits and
security profile. Use a pod with no publication bucket or API credentials
for this step. Enable rendering only after this test confirms that the browser
sandbox and private network and process namespaces work together.

Create a dedicated Kubernetes Secret in the application namespace holding
`HANMOTO_RENDERER_TOKEN`. Generate the value with
`openssl rand -base64 32 | tr '+/' '-_' | tr -d '='` and deliver it to the
Secret through standard input. Record the Secret as a runtime dependency and
include it in the application review with `--env-secret-resource RESOURCE-ID`.

Set `HANMOTO_NAGARE_RENDERER_SECRET` to the Secret name before rendering both
`nagare/Buckets.hs` and `nagare/Config.hs`. The bucket plan adds the
renderer identity with read access. The application plan adds the private
`hanmoto-renderer:8082` Service and binds the token to the API and renderer.
An unset variable omits the workload and leaves pending thumbnails queued.

## Connect a Mori registry

Hanmoto asks a Mori registry for a project's canonical name before it records an association.
Without a registry, publishing works and association requests fail with `reference_unavailable`.

Create a Mori principal with `read` on the namespaces whose projects people may publish into, and
mint a personal token for it. The registry must run mori://shinzui/mori commit `c9b2125f` or later,
which answers reference resolution for read principals. Store the token in the application's managed
secret and set the registry's HTTPS origin before rendering the app:

```bash
nagarectl secret set hanmoto HANMOTO_MORI_TOKEN --config nagare/Config.hs --version TOKEN
export HANMOTO_NAGARE_MORI_URL=https://mori.example.org
```

Only the API service receives the URL and the token. Grant each publisher or team `publisher` on
`project:<namespace>/<name>` in the En tenant. To disconnect the registry, unset the variable and
apply a new review. Recorded associations stay in place.

## Provision the resources

Set `HANMOTO_NAGARE_NAMESPACE` when the namespace is not `personal`, and `HANMOTO_NAGARE_DB_SERVER` when the server is not `shared-pg`. Review and apply each document.

```bash
nagarectl bucket plan --file nagare/Buckets.hs --save-plan ./bucket-review
nagarectl inventory apply ./bucket-review --yes
nagarectl keyset plan --file nagare/KeySets.hs --save-plan ./keyset-review
nagarectl inventory apply ./keyset-review --yes
nagarectl db app-database plan --config nagare/AppDatabases.hs --save-plan ./database-review
nagarectl inventory apply ./database-review --yes
```

Run the cloud review after the bucket review. It creates the Google bucket and one keyless Google service account per grant. The application review is refused with `bucket-cloud-identity-missing` until it has run.

```bash
nagarectl platform bootstrap plan
```

## Publish the image

The flake builds one image for the workloads on `x86_64-linux`. The API is its default command.

```bash
nix build .#packages.x86_64-linux.dockerImage
nix run .#packages.x86_64-linux.dockerImage.copyTo -- docker-archive:hanmoto.tar:hanmoto:TAG
nagarectl app image-plan --archive hanmoto.tar --destination REGISTRY/hanmoto:TAG --key hanmoto
```

`image-plan` prints the image resource ID that the application review names.

## Deploy the application

Set the two credentials once per context. Each value is read from standard input.

```bash
nagarectl secret set hanmoto HANMOTO_SHOMEI_CLIENT_SECRET --config nagare/Config.hs --version TOKEN
nagarectl secret set hanmoto HANMOTO_EN_KEY --config nagare/Config.hs --version TOKEN
```

Export the planning settings that [`nagare/Config.hs`](../../nagare/Config.hs) lists in its header, then review and apply the application. The viewer host and the share host are two different hosts outside the content domain.

```bash
export HANMOTO_NAGARE_IMAGE=REGISTRY/hanmoto HANMOTO_NAGARE_TAG=TAG
export HANMOTO_NAGARE_VIEWER_HOST=hanmoto.example.org HANMOTO_NAGARE_SHARE_HOST=hanmoto-share.example.org
export HANMOTO_NAGARE_SHOMEI_URL=https://shomei.example.org HANMOTO_NAGARE_EN_URL=https://en.example.org
nagarectl app deploy --file nagare/Config.hs --tag TAG --image-resource RESOURCE-ID \
  --env-secret-resource standalone:appdb-hanmoto-pg/hanmoto-pg/runtime-credential \
  --hook-affects hanmoto-migrate=standalone:appdb-hanmoto-pg/hanmoto-pg/database-hanmoto \
  --save-plan ./app-review
nagarectl inventory apply ./app-review --yes
```

For a browser interface hosted separately, export `HANMOTO_NAGARE_UI_ORIGINS` before reviewing the application. Use a comma-separated list of exact HTTPS origins, for example `https://ui.example.org,https://admin.example.org`. The plan sets `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS` on the API service. An empty setting keeps cross-origin management disabled. [Interface guide](build-a-management-interface.md)

The hook applies migrations before the Service and the Worker are promoted. An application's service cannot bind an app database, so the API reads `DATABASE_URL` from the runtime Secret `hanmoto-pg-runtime`, which the review names as an external dependency.

The image reference is the bare name `hanmoto` on a context with its own registry. When Shomei and En are the platform's own, set their in-cluster service URLs, set `HANMOTO_NAGARE_SHOMEI_ISSUER` to the public issuer, and bind the En tenant key with `nagarectl en-tenant bind hanmoto --app hanmoto --config nagare/Config.hs --read-write-as HANMOTO_EN_KEY --version TOKEN`.

## Update the En tenant schema

When the platform provides En, its operator declares the tenant schema in
the context. Planning the platform applies schema changes and restarts the
En service that gates every sign-in. The context operator must review and
apply this platform change before the application review that deploys a
collection build. See [En tenants](mori://shinzui/nagare/okf/user-documentation/concepts/DOC-10).

For Labs, synchronize [config/publication.en](../../config/publication.en)
with the deployed copy in `mori://tan/tan-ng-labs` at the project-relative
path `contexts/en/hanmoto.en` in that review (artifact URI pending).
Record the review identifier and confirm the live `tenant-hanmoto.en` and
source have the same hash, following the
[2026-11-28 release record](../acceptance/2026-11-28-labs-events-release.md).

## What the workloads read

Nagare injects the bindings. Hanmoto reads them under the names Nagare gives them.

| Variable | Read by | Meaning |
| --- | --- | --- |
| `NAGARE_BUCKET_HANMOTO_PUBLICATIONS_BACKEND` | API, gateway | Must be `gcs`. |
| `NAGARE_BUCKET_HANMOTO_PUBLICATIONS_NAME` | API, gateway | The Google bucket. |
| `NAGARE_BUCKET_HANMOTO_PUBLICATIONS_SERVICE_ACCOUNT` | API | The account that signs upload URLs. |
| `GOOGLE_APPLICATION_CREDENTIALS` | API, gateway | The keyless credential configuration. |
| `NAGARE_KEYSET_HANMOTO_VIEW_GRANTS_DIR` | API, gateway | The key set directory. |
| `DATABASE_URL` | API, hook | The runtime or migration connection. |

The API sets `HANMOTO_STORAGE_BACKEND=platform` to select the bound bucket. It signs each view grant with the key whose status is `active`. The gateway accepts every published key. Both reread the key set every 30 seconds, so a rotation needs no restart. The API obtains its Google access token by exchanging the workload's identity token and holds no key.

## Verify

`just deployment-render-test` renders the application without a context and validates the API, gateway and renderer configurations against the rendered settings. Set `NAGARECTL` when `nagarectl` is not on `PATH`.

Run `tests/acceptance/deployed.py` with `HANMOTO_ENDPOINT`, `HANMOTO_TOKEN` and `HANMOTO_CLI` to publish, view and probe the signed upload through public routes. [Initial Labs deployment evidence](../acceptance/2026-11-26-labs-intranet-deployment.md)

For a browser-enabled deployment, confirm the new revision serves all traffic and
`/health/ready` returns 200. Have a publisher sign in with the [personal CLI](publish-and-revise.md)
and publish an HTML bundle with a linked stylesheet. Have a separate member with
Viewer access open the emitted `viewerUrl` in Chromium and Safari or WebKit.
Confirm the publication, revision and view-grant requests return 200 and the
authored text and stylesheet render. Publish an update and open
`currentViewerUrl` to confirm it follows the new revision. Verify that a member
without a publication role sees neither the title nor the content.
[Labs rollout and reader verification](../acceptance/2026-12-04-multi-server-publishing.md)
