---
type: Guide
title: "Build a publication management interface"
description: "Use the Hanmoto API to list, publish, share, and administer publications from a browser."
docId: DOC-7
tags: ["api", "browser", "administration"]
timestamp: 2026-12-31T17:44:00Z
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-27T15:00:00Z"
---

# Build a publication management interface

## Use the Labs browser interface

Open **Publications** from the Labs portal when it is available, or go to
the Hanmoto viewer host and sign in with Labs. Search for publications you can
open. A publication’s detail page links to its latest revision and any
labelled revisions. Editors can open additional revisions from history.

With publishing permission, choose **New publication** or **Publish a revision**.
Select an HTML file or a folder containing a top-level `index.html` and its
relative assets. If a publish is interrupted, reselect the same files to
resume the pending upload. If the latest revision changed, review it before
confirming another publish.

With sharing permission, choose **Share** on publication details. **Latest
revision** follows new releases, while **This revision** copies a pinned link.
A member link uses the recipient’s own access. A guest link allows anyone
holding it to open the selected revision until expiry. Copy its URL when you
create it and use **Active links** to revoke it. A denied member can ask the
sender to check their Viewer role.

## Sign in and discover capabilities

Use Shomei's browser sign-in flow to obtain an access token. Send it as
`Authorization: Bearer <access-token>` on each management request. Hanmoto
introspects the token on every request, so revocation takes effect on the next
request. Agents use Shomei machine or delegated tokens.

Start with `GET /v1/session`. Use its `capabilities` to show the actions
available across the deployment. For example, show **New publication** for
`create_publication`, **New collection** for `create_collection` and the administration area for `administer`. Ignore
capability names your client does not recognize.

Use `GET /v1/publications/{publication}` to enable actions on an individual
publication. Its `capabilities` can include `view`, `publish`, `manage`,
`erase`, and `share_external`. Treat them as UI hints. The server checks each
call through En, and a role change can produce `403 permission_denied` after
the UI has rendered an action.

## Load and page lists

Start a forward walk with `GET /v1/publications?first=20`. Render each
`edges[].node`. If `pageInfo.hasNextPage` is true, use the response's
`endCursor` as the URL-encoded `after` value on the next request. To walk
backward, use `last=20` and pass the current page's `startCursor` as
`before` while `hasPreviousPage` is true. Keep cursors opaque and restart
from the first page when filters change.

The general catalog accepts `status=active|archived`, `relation=any|owned|managed|editable|granted`,
`collection=col_…` and `q` for a title substring. The default status is `active`. Revision history,
collections, role holders, share links, labels, activity and administrator lists use the
same page envelope.

Use `relation=granted` for a personal reading list. It includes publication
roles assigned to the caller or their teams, including roles on the
publication's collection. Use `relation=any` for all visible publications,
including those the caller can see through deployment administration.
Archived rows still require management access.

A list's 400 response uses `application/json` with a `RelayPageError` body.
The pagination codes are `invalid_integer`, `invalid_cursor`,
`mixed_pagination_directions`, `negative_page_size`, and
`page_size_too_large`. Invalid listing filters use `invalid_filter`. Check
`parameter` to identify the input and restart the walk if a cursor is rejected.

## Retry changes and handle conflicts

For operations with an `Idempotency-Key` header in the contract, generate one
key of 1 to 256 characters per user intent. Persist it as long as you may retry
that intent. Reuse the key and request body after losing the response to avoid
applying the change again. Create a new key for a changed request. The upload
flow uses a separate key for publication creation and reuses a revision
operation key for preparation, file uploads, and publishing.

Management errors use `application/problem+json`. Branch on `code` and use
`title` and `detail` for messages. Automatically retry a returned problem only
when `retryable` is true. After an interrupted request with no response, retry
with the original idempotency key.

| HTTP status | Codes | UI behavior |
| --- | --- | --- |
| 400 | `idempotency_key`, `operation_key`, `body_parse_error`, `bad_request`, `page_limit`, `title`, `owner`, `metadata`, `publication_id`, `collection_id`, `revision_id`, `share_id`, `share_expiry`, `share_note`, `share_scope` | Correct the indicated input and submit a new intent. |
| 400 | `manifest`, `entry_path`, `path`, `digest`, `file_size`, `media_type`, `upload_id`, `upload_missing`, `file_not_declared`, `entry_text` | Check the manifest and upload state before continuing. |
| 401 | `invalid_credentials` | Renew the session through Shomei. |
| 403 | `permission_denied`, `owner_required`, `cors_origin_denied` | Refresh capabilities and check the caller's access. A browser blocks responses when its origin is disallowed. |
| 404 | `publication_unavailable`, `collection_unavailable`, `not_found` | Refresh the publication or revision selection. A draft without a current revision also returns `publication_unavailable` from `/current`. |
| 409 | `current_conflict`, `operation_key_conflict`, `publication_exists`, `publication_conflict`, `collection_exists`, `collection_conflict`, `generation_changed`, `upload_expired`, `revision_withdrawn` | Reload state. Use a fresh key for a revised intent, or prepare a fresh upload after expiry. |
| 405, 406, 415 | `method_not_allowed`, `not_acceptable`, `unsupported_media_type` | Check the route's method, `Accept` and request content type. |
| 413 | `max_files`, `max_file_bytes`, `max_total_bytes`, `max_manifest_bytes` | Reduce the bundle and rebuild the manifest. |
| 500 | `internal_error` | Report the failure. |
| 503 | `authorization_unavailable`, `view_signing_unavailable`, `sharing_unavailable`, `database_unavailable`, `upload_signing_unavailable`, `storage_unavailable` | Retry with backoff and keep the same key for a pending mutation. |

When publishing or moving the current pointer, send
`"expectedCurrent": {"revision": "<current revision ID>"}` to protect a
revision the user has inspected. Set `expectedCurrent` to `{"revision": null}` to require an
empty current pointer. A `409 current_conflict` supplies `actualCurrent`
with the current revision ID or null. Show that the current revision has
changed and let the user reload before submitting a new intent.

## Upload and publish a revision

Use the API proxy for a browser upload. Start with an existing publication or
create one at `PUT /v1/publications/{publication}` using a fresh `pub_` TypeID
chosen by the client. In the steps below, each route is relative to
`/v1/publications/{publication}`.

1. Send `POST /uploads` with `entryPath` and a `files` array. Each file
   declares its relative `path`, lowercase hex `sha256`, byte `size`, and
   `mediaType`. Keep the `uploadId` and the list of `missing` digests.
2. For every missing digest, send the raw bytes as a `Blob` with
   `Content-Type: application/octet-stream` to
   `PUT /uploads/{uploadId}/{digest}`. Skip files whose digests are already
   present. Confirm `staged` for each uploaded digest.
3. Send `POST /publish` with `uploadId` and `setCurrent`. Use
   `expectedCurrent` if the user is updating an inspected current revision.
4. Use the resulting `externalFollowCount` to tell the user how many
   active external follow-current links are affected when the current
   pointer changes.

## View and share content

Open a revision's `viewerUrl` or request a short-lived grant through
`POST /revisions/{revision}/view-grant` relative to the publication.
The viewer opens content on a separate origin in a sandboxed frame. Keep UI
behavior in your own page and treat the content frame as isolated.

Display a share's URL immediately on successful creation. Later share listings
return the share ID and lifecycle metadata. If the creation response is lost,
retry with its key to get the share ID, revoke it, and issue a new link.
[Share a publication with a guest](share-a-publication.md)

Use `GET /v1/shares?creator=me&status=active&first=20` for a cross-publication
list of links the caller created on active publications where they still have
`share_internal`. Omitting `creator` selects `me`, and other values return
`403 permission_denied`. The publication-specific share list is also available
at `GET /v1/publications/{publication}/shares`.

Both cross-publication listings return `publication` and the current `title`
alongside the share ID and lifecycle fields on each `edges[].node`. An erased
publication has a null title in the administrator listing. Pages sort by
`createdAt` descending and share ID ascending. Use `endCursor` with `after` or
`startCursor` with `before`, preserving the filters between requests. Both
routes default to 20 results and accept up to 100 per page.

`status` accepts `active`, `revoked`, `expired`, or `any` (the default).
Hanmoto evaluates expiry at request time. A revoked link keeps that status
after its expiry passes.

## Build collection screens

For **New publication** and **Move to collection**, open the picker with
`GET /v1/collections/suggestions?relation=editable`. It shows recent
collections the caller can contribute to. Wait about 200 ms after the last
keystroke, then add the URL-encoded input as `q`, for example
`GET /v1/collections/suggestions?relation=editable&q=boa`. Discard responses
that no longer match the current input. Show each suggestion’s `title` and
`owner`. If `hasMore` is true, invite the user to type more. Titles can
repeat, so submit the selected `collection` ID.

1. For an A–Z list, page `GET /v1/collections?sort=title&first=20`. Omit
   `sort` for recent updates first. Both orders accept
   `relation=any|owned|managed|editable|granted` and a title substring `q`.
   Use `relation=granted` to show collections shared with the caller or their
   teams in a personal library. Use `relation=any` to include all visible
   collections, including those visible through deployment administration.
   Restart from the first page when the order or filters change.
   Load `GET /v1/collections/{collection}` for the summary,
   `publicationCount` and capabilities. Use `view`, `contribute`, `manage` and
   `delete` as hints. The server checks each action again. An invisible
   collection gives 404, while lack of access to a publication gives 403.
2. Create with `PUT /v1/collections/{collection}`, a client-generated `col_…`
   TypeID, `Idempotency-Key` and `{"title":"Board reviews"}`. Save both the ID
   and key for retries. Rename with PATCH on that path and send the full
   title and description. Transfer with PUT on `/owner` and an `owner` field
   naming a person or team. Transfer needs the same authority as deletion.
3. Reuse the publication role editor. Page `GET /v1/collections/{collection}/roles/{role}`
   separately for `owner`, `manager`, `editor`, `commenter` and `viewer`.
   Grant with `PUT /v1/collections/{collection}/roles`, a fresh key and
   `{"principal":"user_…","role":"Viewer","present":true}`. Use capitalized
   roles in changes and lowercase roles in paths and responses. Set `present`
   to false to revoke. Use transfer for the owner.
4. On a publication, render `summary.collection` only when present. Show
   “Unnamed collection” if its `title` is null. Use its `collection` ID to
   page `GET /v1/publications?collection=col_…`. To create directly in the
   collection, include this ID in the publication draft’s `collection` field.
5. For publication managers show a separate “From collection” section using
   `GET /v1/publications/{publication}/collection/roles/{role}`. Retry a
   503 `database_unavailable` after recovery, including on a later page.
   Discard stale results when the collection changes.
6. Show move and remove only with `manage` on the publication. Use
   `PUT /v1/publications/{publication}/collection` with `{"collection":"col_…"}`
   to add or move. A visible destination without contribution rights returns
   403 `permission_denied`. DELETE on that path removes membership. Replay
   the exact request and key after a lost response, even after losing
   management access. On 409 `collection_conflict` refresh membership and
   allow a competing move or deletion to finish.
7. Before `DELETE /v1/collections/{collection}`, warn that every publication
   stays but loses shared access. Direct grants survive and already issued
   content grants can last until expiry. Show the newest changes from
   `GET /v1/collections/{collection}/activity`. An `administrative` value of
   true marks an action that needed deployment administrator authority.

See the [collection contract](publication-api.md#collections) for examples.

## Build the administrator area

Administrators can see every active collection through the ordinary
`GET /v1/collections` listing.

Operators grant the administrator relationship in En. An administrator can
page the full catalog at `GET /v1/admin/publications`, including archived
publications and erased tombstones, and list administrators at
`GET /v1/admin/administrators`. Use the ordinary publication routes to inspect
content, transfer ownership, revoke links, or erase a publication.
Publishing requires its own publication permission. Activity entries with
`administrative: true` identify actions that relied on inherited authority.
[Provision deployment administrators](operate-standalone.md#deployment-administrators)

Use `GET /v1/admin/shares?status=active&owner=<subject>&audience=External&first=20`
to page through an owner's active external links. The route requires
`can_administer` on `publication_policy:hanmoto` and defaults to all issued
links. The optional `owner`, `publication`, `audience`, and `status` filters
combine with AND. `owner` is the publication's current owner, while each
result's `creator` records who issued the link. `publication` accepts the
publication ID, and `audience` accepts `Internal` or `External`.

## Configure the browser origin

Ask the deployment operator to include your UI's exact scheme, hostname, and
port in `HANMOTO_MANAGEMENT_ALLOWED_ORIGINS`. On Nagare the planning setting
is `HANMOTO_NAGARE_UI_ORIGINS`. Send the bearer token explicitly in the
`Authorization` header. The generated OpenAPI document is the exact HTTP
contract. [Nagare runbook](deploy-on-nagare.md) · [OpenAPI](../openapi.json)
