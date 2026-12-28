# Changelog

All Hanmoto packages share one version. `hanmoto-core`, `hanmoto-api` and
`hanmoto-client` are published to Hackage; the service packages are not.

## 0.1.0.0 — 2026-12-28

First release of Hanmoto (版元), the service that publishes agent- and
human-authored HTML with stable identities and immutable revisions.

### New Features

- Canonical publication manifests and identities, with a persisted revision
  lifecycle on the Keiro event-sourced runtime.
- Revision storage on the local filesystem or in Google Cloud Storage, with
  keyless upload signing, verified publishes and storage cleanup.
- Access checked by Shomei and En: publication roles, permissions inherited from
  collections, inherited administration and an administration audit.
- Collections with shared roles, batch membership changes, title ordering,
  visible-name suggestions and recovery of interrupted changes.
- Revocable and pinned guest share links, plus share links listed across
  publications.
- A management API with Relay-paginated catalogs, caller capabilities,
  collaborators, labels, activity and discussion sources, described by an
  OpenAPI schema.
- An isolated gateway that serves signed revisions and revision thumbnails,
  with optional Kansoku page-view analytics controlled per publication.
- Optional association of publications with Mori projects, an association feed
  and resolver for Mori, and `hanmoto.v1` facts published through an outbox to
  Redpanda and served over HTTP.
- The `hanmoto` CLI: publish files and bundles, select named deployments, sign
  in, recover tracked publications, list visible publications, manage roles and
  shared collections, read offline guides, report its version and build
  revision, and launch interactive publishing assistance.
- A browser viewer and member catalog for browsing, publishing and sharing.
- Deployment on Nagare, with keyless GCS storage, a Mori registry binding and
  agent owners taken from Meibo.
