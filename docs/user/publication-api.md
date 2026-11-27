---
type: Reference
title: "Publication API and discussion sources"
description: "Find the typed management contract and the status of revision-bound discussion operations."
docId: DOC-3
tags: ["api", "revisions", "discussion"]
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

The per-publication routes offer uploads and publishing, revision history and
view grants, lifecycle and ownership changes, role holders at `/roles/{role}`,
guest link lifecycles at `/shares`, revision labels at `/labels`, and audit
entries at `/activity`. The publication ID identifies the collection. The
revision ID and its sequence identify an immutable revision. The manifest
digest identifies the authored entry and assets.

The generated OpenAPI document and the Haskell client derive from the
same Servant contract. The guide covers browser authentication and
uploads, pagination, idempotency, and handling errors.
[Interface guide](build-a-management-interface.md) · [OpenAPI](../openapi.json) · [Haskell client](../../hanmoto-client/src/Hanmoto/Client.hs)

## Discussion sources

The discussion-source routes are relative to `/v1/publications/{publication}`. Each requires an authorized reader and a `canonicalRef` query parameter that matches the trusted publication association.

| Operation | Result |
| --- | --- |
| `GET /discussion-source` | Returns the descriptor, canonical entry text, and pinned viewer URL. Optional `revisionNumber` and `manifestDigest` select and verify a retained revision. |
| `POST /discussion-source/validate-passage` | Validates the exact quote, optional prefix and suffix, and scalar offsets against a captured revision number and digest. Returns the original snapshot. |
| `POST /discussion-source/resolve-passage` | Looks for the saved passage in the current revision. Returns `unchanged`, `relocated`, `ambiguous`, or `orphaned` and preserves the original snapshot. |

Selectors use `hanmoto-canonical-text/1` and half-open Unicode scalar offsets. The browser bridge maps DOM UTF-16 positions to scalar coordinates. Hidden subtrees are excluded from the canonical text. An ambiguous result returns candidate ranges without selecting one.

These operations pass with a trusted association fixture and real PostgreSQL. The packaged standalone API returns `reference_unavailable` for member discussion operations until the association lookup is connected. Guest tokens and content grants authorize viewing alone. Thread creation and reopening live in the composed Kikan and Danwa workflow. [Discussion ExecPlan](../plans/8-serve-authorized-publication-descriptors-and-resolve-discussion-passages.md)
