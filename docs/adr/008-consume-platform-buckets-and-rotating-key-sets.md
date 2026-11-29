# ADR 008. Consume platform buckets and rotating key sets

Status accepted, 2026-11-26.

## Context

mori://shinzui/nagare/okf/improvement-requests/concepts/IR-55 gives an
application a private object bucket with one keyless credential per workload,
a content domain routed to one worker with the request's own Host header, and
an Ed25519 key set that the platform generates and rotates in place. Hanmoto
needs separate identities for the API and the content gateway, and
[ADR 006](006-bind-view-grants-to-isolated-origins.md) gives the gateway only
verification keys and read access.

On a cloud context the bucket credential is a workload identity federation
configuration. Unkai 0.1.0.1 reads service account, user and token file
credentials. See [FRIC-12](../friction-log/12-unkai-cannot-read-a-workload-identity-federation-credential.md).

## Decision

Declare the deployment in `nagare/` as one application with three workloads on
one image. The API service reads and writes the bucket, signs upload URLs as
its own account, signs view grants and reads the runtime database user's URL
from that user's Secret, because an application's service cannot bind an app
database. The
gateway worker reads the bucket, verifies grants, binds no database and
inherits no application secret. A release-only hook applies migrations with the
migration user before promotion. The guest share shell stays on the API under
its own host outside the content domain, because a content route owns every
host of its domain.

An operator can opt the gateway into Kansoku using a collector HTTPS origin,
a canonical viewer HTTPS origin and one separately provisioned, ingest-only
write key. Keep the query credential external to Hanmoto. Export the delivery
from [ADR 006](006-bind-view-grants-to-isolated-origins.md) as a Kansoku page
view with a pinned viewer route assembled from the deployment origin and the
verified publication and revision IDs. Keep bearer paths, identity, request
metadata and authored content outside the event. The provider's account and
canonical page-view contracts are documented at
`mori://shinzui/kansoku/okf/adrs/concepts/ADR-3` and
`mori://shinzui/kansoku/okf/adrs/concepts/ADR-4`.

Use an in-memory bounded queue, nonblocking admission and finite retries of
the same encoded event. Drop observations on saturation and discard backlog
on shutdown. Collector failures cannot change gateway readiness or a reader's
response. When the settings are absent, the gateway starts no exporter.

On Nagare, the gateway's managed environment stays disabled. The deployment
maps the opt-in to a reference for one key in a dedicated runtime Secret.
The API and migration work do not receive the analytics settings. Derive the
reporting origin from the configured viewer host. Kansoku's account retention
applies to accepted analytics independently of Hanmoto withdrawal and erasure.

Read the platform's bindings under the names the platform gives them. Select
the bound bucket with the storage backend `platform`. Accept the `gcs` backend
and refuse any other at configuration check. Hanmoto has no S3 adapter, so a
local Nagare context cannot run the storage path.

Read the key set from its directory. Sign with the single key whose status is
`active` and verify with every published key. Reread the files every 30
seconds and keep the last good document when a read fails. A view grant lives
at most one hour, and the declared overlap is two hours.

Exchange the workload's identity token at the Security Token Service, obtain an
access token for the bound account from IAM Credentials, and hand it to Unkai
through a private token file refreshed before expiry. Remove this exchange when
Unkai reads `external_account` configurations.

The seed file and verification key file settings remain for deployments
outside Nagare.

## Consequences

No workload holds a Google key or the other workload's rights. The gateway
manifest never names the private key Secret. Key rotation and credential
refresh need no restart. The declared bucket and key set names `hanmoto-publications`
and `hanmoto-view-grants` are part of the executables' environment contract. They carry
the application's name because a bucket name is shared across a context.

A cluster rebuild generates new keys, so outstanding view grants fail once and
the viewer requests a replacement. The image builds only for `x86_64-linux`,
the Linux system the selected runtime generation retains.
