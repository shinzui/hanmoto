# ADR 021. Render thumbnails in an isolated worker and store them beside manifests

Status accepted, 2026-12-18.

## Context

Publication lists need a small but legible preview of a revision. Capturing a
preview runs the author's code. The API has database and signing authority.
The content gateway records completed entry deliveries and can count them
as page views. [ADR 006](006-bind-view-grants-to-isolated-origins.md)
already defines the gateway's isolation and representation rules.

## Decision

A private renderer workload with read-only object access renders one
revision at a time by default. The trusted parent reads the manifest and
fulfills requests for that revision over bounded private pipes. A new
sandboxed headless Chromium runs for each job, uses a synthetic origin with
the shared content policy, and has its own network and process namespaces.
The renderer must pass launch, sandbox, namespace and image checks before
it can become ready. Startup fails if the target cannot provide the boundary.

The API queues a thumbnail in the publication transaction and writes the
first successful picture to publication storage. Each claim carries a
unique identifier, and completion and cleanup share the existing publication
lock. Retirement removes thumbnail state and queues generation-checked
deletion in the same transaction. The authorized management route uses
revision permissions and withholds the image when the caller relies on
inherited administrator access. Thumbnails produce no view grants or page
views.

## Consequences

Publishing does not wait for Chromium. The shared Nagare image includes the
matched driver, runtime, browser and fonts. Any new runtime or image release
needs an isolation smoke test before enabling the workload. Historical
revisions enter the queue on upgrade. Operators can disable capture by
omitting the renderer settings, while the API can still serve and delete
existing thumbnails.
