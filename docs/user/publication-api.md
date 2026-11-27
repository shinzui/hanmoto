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

The management API accepts a Shomei access token in the Authorization bearer header. The [OpenAPI document](../openapi.json) defines the wire vocabulary, including upload preparation, revision history, view grants, role management, and guest links. The [Haskell client](../../hanmoto-client/src/Hanmoto/Client.hs) derives its routes from the same Servant contract.

A publication ID identifies the collection of revisions. A revision ID and its sequence identify a single immutable revision. The manifest digest identifies the authored entry and assets. The viewer link for a revision points to the viewer shell, which requests a short-lived grant for the isolated content origin.

On an active publication, managers can page role holders at `/roles/{role}`
and share links at `/shares`. The share listing includes lifecycle status and
never repeats the guest URL. Viewers can page labels at `/labels` in name order.
These three paths are relative to `/v1/publications/{publication}`.

## Discussion sources

The discussion-source routes are relative to `/v1/publications/{publication}`. Each requires an authorized reader and a `canonicalRef` query parameter that matches the trusted publication association.

| Operation | Result |
| --- | --- |
| `GET /discussion-source` | Returns the descriptor, canonical entry text, and pinned viewer URL. Optional `revisionNumber` and `manifestDigest` select and verify a retained revision. |
| `POST /discussion-source/validate-passage` | Validates the exact quote, optional prefix and suffix, and scalar offsets against a captured revision number and digest. Returns the original snapshot. |
| `POST /discussion-source/resolve-passage` | Looks for the saved passage in the current revision. Returns `unchanged`, `relocated`, `ambiguous`, or `orphaned` and preserves the original snapshot. |

Selectors use `hanmoto-canonical-text/1` and half-open Unicode scalar offsets. The browser bridge maps DOM UTF-16 positions to scalar coordinates. Hidden subtrees are excluded from the canonical text. An ambiguous result returns candidate ranges without selecting one.

These operations pass with a trusted association fixture and real PostgreSQL. The packaged standalone API returns `reference_unavailable` for member discussion operations until the association lookup is connected. Guest tokens and content grants authorize viewing alone. Thread creation and reopening live in the composed Kikan and Danwa workflow. [Discussion ExecPlan](../plans/8-serve-authorized-publication-descriptors-and-resolve-discussion-passages.md)
