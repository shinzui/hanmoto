---
type: Reference
title: "Publication API and discussion sources"
description: "Find the typed management contract and the status of revision-bound discussion operations."
docId: DOC-3
tags: ["api", "revisions", "discussion"]
timestamp: 2026-12-31T17:44:00Z
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
---

# Publication API and discussion sources

## Management

The management API accepts a Shomei bearer access token. Start at
`GET /v1/session` for deployment capabilities, `GET /v1/publications`
for the filtered Relay catalog, and `GET /v1/publications/{publication}`
for publication details and action capabilities. Deployment administrators
also use `GET /v1/admin/publications` and `GET /v1/admin/administrators`.

Callers with `enroller` or `administrator` on the deployment enroll people
with `PUT /v1/admin/members`. Its body is `{"subjects": ["user_…"]}` with 1 to
100 IDs, and the response gives each distinct ID the outcome `enrolled`,
`already_member` or `invalid`. The request takes no idempotency key and is
safe to repeat. `GET /v1/admin/members/{member}` reports whether a person has
`access` and whether it is `direct` or `viaTeam`. A request with no IDs or too
many, or a check of a malformed ID, answers 400 `member`.
[Manage deployment members](operate-standalone.md#manage-deployment-members)

The per-publication routes offer uploads and publishing, revision history and
view grants, lifecycle and ownership changes, role holders at `/roles/{role}`,
guest link lifecycles at `/shares`, revision labels at `/labels`, audit
entries at `/activity`, and the Mori project association at `/association`. The publication ID
identifies a publication and its entire revision history. Manage shared roles
at `/v1/collections` and membership at `/v1/publications/{publication}/collection`.
The
revision ID and its sequence identify an immutable revision. The manifest
digest identifies the authored entry and assets.

The generated OpenAPI document and the Haskell client derive from the
same Servant contract. The guide covers browser authentication and
uploads, pagination, idempotency, and handling errors.
[Interface guide](build-a-management-interface.md) · [OpenAPI](../openapi.json) · [Haskell client](../../hanmoto-client/src/Hanmoto/Client.hs)

Use `GET /v1/publications?relation=granted` to list publications visible
through roles on the publication or its collection. These roles may be
assigned to the caller or their teams. Access through a share link or
deployment administration alone is excluded. The default `relation=any`
includes administrator visibility. Archived rows always require management
access.

## Revision thumbnails

`GET /v1/publications/{publication}/revisions/{revision}/thumbnail` returns a
1920 × 1200 WebP of the first screen of the revision's entry page. Existing
640 × 400 previews stay available until a new capture succeeds. The response
carries an `ETag` and `Cache-Control: private, no-cache`. Send the ETag in
`If-None-Match` to reuse the cached image on a bodyless 304 response.

Thumbnails usually appear a few seconds after publishing when the renderer is
enabled. Revisions without a successful capture return `404 thumbnail_unavailable`.
The usual revision permissions apply, including history permissions where
required. Deployment administrators need a role of their own on the
publication to receive its thumbnail. Accessing a thumbnail records no
`view_granted` activity. Withdrawal and erasure remove the image.

## Publication analytics

`GET /v1/publications/{publication}` includes `analyticsEnabled`. It defaults
to `true` for new publications and publications created before this setting.
The value is the publication's preference. Counting views also requires the
deployment to enable the Kansoku exporter.

To change the preference, authenticate with fresh `can_manage` authority
and send an idempotency key.

```bash
curl --fail-with-body -X PUT "$HANMOTO_URL/v1/publications/$PUBLICATION_ID/analytics" \
  -H "Authorization: Bearer $HANMOTO_TOKEN" \
  -H "Idempotency-Key: $OPERATION_KEY" \
  -H 'Content-Type: application/json' \
  -d '{"analyticsEnabled":false}'
```

HTTP 200 returns `{"analyticsEnabled":false}`. Replay with the same key and
value returns that operation's response. Reusing the key for a different
request returns HTTP 409. Fetch publication detail for the current value.
Each change appears at `GET /v1/publications/{publication}/activity?kind=analytics_changed`
with the verified actor, the new value and whether inherited administrative
authority was used. Assigning the existing value leaves the activity count
and export cutoff unchanged.

Previously issued member and guest grants still serve the entry after
opt-out. Re-enabling permits fresh deliveries from the new enabled interval.
See the [standalone runbook](operate-standalone.md#count-artifact-deliveries-in-kansoku)
for delivery timing and metrics queries.

## Project associations

`PUT /v1/publications/{publication}/association` with `project` and `slug` associates a publication with one canonical Mori project. Send an `Idempotency-Key`. Hanmoto normalizes the project through Mori's `GET /v1/refs/resolve` and stores the canonical identity. A first association needs `can_publish` on the publication and `can_publish_into` on the En `project` object named by the project's namespace and name, such as `project:shinzui/kikan`. Moving an associated publication or calling `DELETE /association` also needs `can_manage`. Repeating the stored association changes nothing and does not call Mori.

`POST /publish` accepts an optional `association` with the same fields. The revision is published first. A failed association is returned as `associationFailure`, holding the problem and the operation key that retries it with `PUT /association`. Repeating the publish request with its own key also retries it.

| Problem | Meaning |
| --- | --- |
| `project`, `slug` | The project is not a Mori project URI, or the slug is not lowercase letters and digits joined by single hyphens. |
| `project_unknown` | Mori has no such project. |
| `slug_taken` | Another publication uses the slug in that project. |
| `association_changed` | The association changed while the request was authorized. Read it and retry. |
| `reference_unavailable` | Mori could not be reached. The problem is retryable. |

Publication details and catalog entries include `association` with the project, slug and unpinned `moriUri`. `PublishResult.moriUri` pins the published revision. Association and dissociation appear in `/activity` as `associated` and `dissociated`.

## Collections

A collection groups publications under one set of shared roles. A publication
can belong to at most one collection. Direct publication roles stay in effect.
A collection owner can manage the publications it contains. Publication ownership,
transfer, erasure and the `owned` filter never pass through the collection.

| Collection role | Access to member publications |
| --- | --- |
| Viewer or Commenter | View |
| Editor | View, read history and publish revisions |
| Manager or Owner | Editor access plus management and internal and external sharing |

### List collections and suggest names

Both requests return only active collections the caller may view. The optional
`relation` selects all visible collections (`any`, the default), those the
caller owns (`owned`), can manage (`managed`), can contribute to (`editable`),
or can view through a role held by the caller or their teams (`granted`).
Administrators see every active collection with `any`. With `granted`,
deployment administration alone gives no listings or suggestions. Both requests match
`q` as a case-insensitive title substring. The characters `%`, `_` and `\`
match literally. Encode a percent sign as `%25` in the URL.

`GET /v1/collections?sort=title&first=20` returns a page of summaries.
`sort=updated` (the default) puts the most recent update first.
`sort=title` uses the first 100 characters of the trimmed, lowercased
title in database collation order. Both break ties by ascending collection ID.
Use `first` and `after` to page forward or `last` and `before` to page backward
(default 20, maximum 100). Switching order with a cursor returns 400
`invalid_cursor`. Unknown sorts or relations and a null character in `q`
return 400 `invalid_filter` with the offending `parameter` in the JSON page error.

`GET /v1/collections/suggestions?q=boa&relation=editable&limit=10` returns
up to `limit` names without cursors. A match at the start of a trimmed title
comes first, then a match just after a space, then any other match. Within
each group the server sorts by the full trimmed, lowercased title and then
by collection ID. A missing or blank `q` uses the listing’s update order.
The server applies `relation` before ranking and limiting suggestions.
For example, `q=boa&limit=2` returns the two higher-ranked titles below.
“Keyboard research” also matches, so the server sets `hasMore` to true.

```json
{
  "suggestions": [
    {"collection": "col_…1", "title": "Board reviews", "owner": "user_…"},
    {"collection": "col_…2", "title": "Annual board pack", "owner": "user_…"}
  ],
  "hasMore": true
}
```

Suggestion errors use `application/problem+json`. The default `limit` is 10.
Supply a whole number from 1 to 20 or the server returns 400 `page_limit`.
An unknown `relation`, a null character in `q`, or more than 200 characters
after trimming `q` returns 400 `bad_request`.

### Create collections and change membership

Use `GET /v1/session` to check `create_collection`. Choose a fresh `col_…`
TypeID and a separate operation key for each change. Retry with the same
identifier, key and body if a response is lost.

```bash
curl --fail-with-body -X PUT "$HANMOTO_URL/v1/collections/$COLLECTION_ID" \
  -H "Authorization: Bearer $HANMOTO_TOKEN" \
  -H "Idempotency-Key: $CREATE_KEY" \
  -H 'Content-Type: application/json' \
  -d '{"title":"Board reviews"}'

curl --fail-with-body -X PUT "$HANMOTO_URL/v1/publications/$PUBLICATION_ID/collection" \
  -H "Authorization: Bearer $HANMOTO_TOKEN" \
  -H "Idempotency-Key: $PLACE_KEY" \
  -H 'Content-Type: application/json' \
  -d "{\"collection\":\"$COLLECTION_ID\"}"
```

- To create a publication in a collection, include `collection` in the
  initial `PUT /v1/publications/{publication}` body. The caller needs
  publication creation and collection contribution rights. An agent’s
  accountable person owns its new publication.
- To add or move a publication, use the second request above. It needs
  `manage` on the publication and `contribute` on the destination.
- To remove it, `DELETE /v1/publications/{publication}/collection` needs
  `manage` on the publication. Repeat the same key to recover the result
  even if removing the link ended your access. The result contains
  `publication`, the resulting `collection` or null, and `changed`.

Filter visible publications with `GET /v1/publications?collection=col_…`.
Each summary has a nullable `collection`. When present it contains the ID
in `collection` and a `title` that is null without collection visibility.
A manager can list direct assignments at `/v1/publications/{publication}/roles/{role}`
and inherited holders at `/v1/publications/{publication}/collection/roles/{role}`.
The latter lists the collection’s assignments, so revoke those at the collection.
A collection owner or administrator can delete a collection. This releases its
publications, preserving their revisions and direct roles.

Publication activity records `collection_changed` with `previousCollection`
and `collection`. Collection activity records `created`, `renamed`,
`role_changed`, `owner_transferred`, `publication_added`, `publication_removed`
and `deleted`. These changes produce no `hanmoto.v1` facts.

| Problem | Meaning |
| --- | --- |
| 400 `collection_id` | Supply a valid `col_…` ID. A malformed listing filter uses `invalid_filter` with parameter `collection`. |
| 404 `collection_unavailable` | The collection is hidden, deleted or absent, or the publication has no collection for an inherited read. |
| 409 `collection_exists` | This collection ID is reserved. A deleted ID cannot be reused. |
| 409 `collection_conflict` | Membership changed concurrently or deletion and a membership change overlap. Refresh and retry after the pending change finishes. |

## Association feed for project indexes

A project index such as Mori reads associations through two routes that need `can_index` on `publication_policy:hanmoto`, granted by the `indexer` relation. That relation grants nothing on any publication: no view grants, history, titles or changes. Deployment administrators do not hold it.

`GET /v1/associations` pages immutable association changes in commit order with Relay `first` and `after`. Keep the last `endCursor` and pass it as `after` to receive only later changes. Apply entries in order, keyed by publication. Each entry holds the publication, `state` (`associated`, `dissociated` or `erased`), project, slug, unpinned `moriUri`, lifecycle, current revision and sequence, the grant-free current `viewerUrl`, and `recordedAt`. A new entry follows an association change and, for an associated publication, any change to its current revision or lifecycle. A dissociated entry names the association it removes. Erasure deletes a publication's earlier entries and leaves one `erased` entry with no project or slug.

`GET /v1/associations/resolve?project=…&slug=…` resolves the current revision, and `&revision=n` pins a sequence number. The `status` is `resolved` with the revision, sequence, lifecycle and grant-free pinned `viewerUrl`; `withdrawn` for a withdrawn pin, never falling back to current; or `unknown` for no association, no such revision or no current revision. Storage outages are `503` problems. Pass the canonical project; aliases are not resolved here. Resolution never says whether a reader may view the publication. The [consumer fixture](../../tests/fixtures/mori-association-feed/v1.json) holds the served shapes. [Feed check](../../hanmoto-server/test/MoriFeedTest.hs)

## Publication events

Hanmoto records the `hanmoto.v1` facts in commit order and offers them over HTTP and, when you run `hanmoto-worker`, over Kafka. Both carry the same message IDs and payloads.

`GET /v1/events` pages the facts with Relay `first` and `after`. Keep the last `endCursor` and pass it as `after` to receive only later facts. Repeat `type` to keep only some event types; an unknown type is rejected. Each entry holds `messageId`, `source`, `eventType`, `schemaVersion`, `publication`, `occurredAt` and the `payload`. The route needs `can_read_events`, granted by the `event_reader` relation on `publication_policy:hanmoto`, which grants nothing on any publication. Erasure removes a publication's earlier facts and leaves its `PublicationErased` fact.

On Kafka, the worker publishes to the topic `hanmoto.publications.v1`, keyed by publication ID. Each message carries Keiro's `keiro-*` headers. The event type is in `keiro-event-type`, and the stable message identity in `keiro-source` and `keiro-message-id`. The JSON payload holds `publication`, `actor`, `occurredAt`, an optional `agentSession`, and the fact's identities: revision ID and sequence, manifest digest, label ID, share ID with audience, pin and expiry, or project and slug. Payloads never include titles, descriptions, notes, label names, withdrawal reasons, authored content, view grants or guest tokens; read those from the API with your own authority.

Kafka delivery is at least once. Deduplicate on the source and message ID, and rely on the key for per-publication order. Delete derived data when `PublicationErased` arrives. The [share-fact fixture](../../tests/fixtures/hanmoto-v1/share-link-facts.json) shows the served share payloads. [Event check](../../hanmoto-server/test/PublicationEventsTest.hs) · [ADR 017](../adr/017-publish-hanmoto-v1-facts-through-the-outbox-to-kafka.md)

## Discussion sources

The discussion-source routes are relative to `/v1/publications/{publication}`. Each requires an authorized reader and a `canonicalRef` query parameter that matches the trusted publication association.

| Operation | Result |
| --- | --- |
| `GET /discussion-source` | Returns the descriptor, canonical entry text, and pinned viewer URL. Optional `revisionNumber` and `manifestDigest` select and verify a retained revision. |
| `POST /discussion-source/validate-passage` | Validates the exact quote, optional prefix and suffix, and scalar offsets against a captured revision number and digest. Returns the original snapshot. |
| `POST /discussion-source/resolve-passage` | Looks for the saved passage in the current revision. Returns `unchanged`, `relocated`, `ambiguous`, or `orphaned` and preserves the original snapshot. |

Selectors use `hanmoto-canonical-text/1` and half-open Unicode scalar offsets. The browser bridge maps DOM UTF-16 positions to scalar coordinates. Hidden subtrees are excluded from the canonical text. An ambiguous result returns candidate ranges without selecting one.

The trusted association is the publication's stored Mori project association. Its unpinned reference, such as `mori://shinzui/kikan/publications/cross-team-initiatives`, is the only `canonicalRef` accepted for that publication. An unassociated publication answers `reference_unresolved`. Guest tokens and content grants authorize viewing alone. Thread creation and reopening live in the composed Kikan and Danwa workflow. [Discussion ExecPlan](../plans/8-serve-authorized-publication-descriptors-and-resolve-discussion-passages.md)
