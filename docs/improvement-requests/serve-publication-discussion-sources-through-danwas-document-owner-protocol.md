---
type: Improvement Request
title: "Serve publication discussion sources through Danwa's document-owner protocol"
description: "Address publication descriptors, passage validation and passage resolution by Mori publication reference and answer them with Kikan contract version 2 records, so Danwa can use Hanmoto as a configured document owner."
timestamp: "2026-12-06T01:39:13Z"
generated:
  by: claude-code/claude-opus-5-5
  at: "2026-12-06T01:39:13Z"
requestId: IR-3
status: proposed
origin: mori://shinzui/kikan
acceptanceCriteria:
  - id: AC-1
    statement: "A descriptor operation addressed by a Mori publication reference returns the contract's document_descriptor for the current or pinned revision."
    verification: "Request the unpinned reference, a pinned reference and a project-alias reference for one associated publication. Each returns the unpinned canonical_ref, the submitted_ref and alias fields, source_kind hanmoto-publication, a content-sha256 revision carrying the revision number, canonical entry text and a member deep link. The pin is preserved."
  - id: AC-2
    statement: "Publication outcomes use the contract's rejection record."
    verification: "Request a withdrawn pin as a permitted member, an unknown association, a publication the caller cannot read and a reference while the resolver is down. Observe revision_withdrawn, reference_unresolved, reference_unresolved and reference_unavailable as {outcome: rejected, code}, with no document-derived field."
  - id: AC-3
    statement: "Validate and resolve operations accept and return contract records with plan 8's scalar-offset and ambiguity rules."
    verification: "Repeat plan 8's capture and resolution cases (repeated quotes, moved and missing passages, hidden text, a non-BMP character, browser UTF-16 offsets submitted as scalar offsets) through the new operations and compare outcomes."
  - id: AC-4
    statement: "Authorization matches the existing discussion-source routes, and a guest share grants no discussion access."
    verification: "Call each operation as a permitted member, a revoked member and a guest share holder. Only the member succeeds, and the others receive reference_unresolved."
links:
  - mori://shinzui/danwa/okf/improvement-requests/concepts/IR-8
  - mori://shinzui/hanmoto/plans/8-serve-authorized-publication-descriptors-and-resolve-discussion-passages
  - mori://shinzui/kikan/plans/52-prove-inline-discussions-on-project-associated-hanmoto-publications
---

# Serve publication discussion sources through Danwa's document-owner protocol

## Context

Danwa runs standalone and integrates with Kikan as an option. It will reach document owners
through one owner-neutral protocol that each deployment configures, requested as
`mori://shinzui/danwa/okf/improvement-requests/concepts/IR-8`. Danwa will hold no
owner-specific code, so an owner whose routes differ conforms on its own side.

The protocol has three operations under a base URL the owner chooses. Each is addressed by the
reference string in a `uri` query parameter:

- `GET {base}/descriptor?uri=&revision=` returns a `document_descriptor`.
- `POST {base}/validate?uri=` with `{contract_version, revision, selector}` returns a
  `selector_validation` carrying `revision`, `selector` and `snapshot`.
- `POST {base}/resolve?uri=` with `{contract_version, original}` returns a
  `selector_resolution`.

Bodies are the records of Kikan's `kikan.inline-document-conversations` contract version 2
(`mori://shinzui/kikan`, project-relative
`docs/architecture/evolution/conformance/inline-document-conversations/CONTRACT.md`,
artifact-level URI pending). Its "Hanmoto publication references" section and records define
publication references, the revision number and token, and the withdrawal and outage outcomes.
A rejection is `{"outcome": "rejected", "code": "<contract code>"}`. Mori's
`/v1/okf/discussion` routes already conform and can serve as the reference shape.

## Gap

Plan 8's routes under `/v1/publications/{publication}/discussion-source` compute the right
results. Checked at `ae43149`, they differ from the protocol in shape:

- They are addressed by publication ID in the path plus a `canonicalRef` query. The protocol
  needs the Mori publication reference (`mori://<namespace>/<project>/publications/<slug>`,
  optionally `/revisions/<n>`) as the only address.
- `DiscussionSource`, `ValidatedPassage` and `PassageResolution` are camelCase owner records.
  They lack `record`, `contract_version`, `submitted_ref`, `alias_of`, `aliases`,
  `source_kind`, `content.availability` and `security_context`. Revisions are `{number, token}`
  without the contract's `owner` and `type`.
- Failures are problem documents. Their codes are already the contract's.

Plan 8 expected Kikan to resolve aliases and normalize these records into contract version 2.
Under Danwa IR-8 that translation moves to the owner.

## Requested change

Serve the three protocol operations for Mori publication references under a base Hanmoto
chooses. Resolve the reference to the publication and revision before authorizing. Mori owns the
publication address grammar and project-alias normalization
(`mori://shinzui/mori/okf/improvement-requests/concepts/IR-74`), and its resolver
`GET /v1/refs/resolve` was delivered under
`mori://shinzui/mori/plans/353-resolve-hanmoto-publications-and-pinned-revisions-through-mori`.
Use it or an equivalent that gives the same canonical result. Keep a resolver outage distinct as
`reference_unavailable`. Then reuse plan 8's handlers, authorization and text map. Report the
unpinned reference as `canonical_ref`, keep the requested pin for content, and carry the revision
number on the revision record. Keep the existing discussion-source routes until their callers
move.

## Acceptance

1. A descriptor operation addressed by a Mori publication reference returns the contract's
   `document_descriptor` for the current or pinned revision. Request the unpinned reference, a
   pinned reference and a project-alias reference for one associated publication. Each returns the
   unpinned `canonical_ref`, the `submitted_ref` and alias fields, `source_kind`
   `hanmoto-publication`, a `content-sha256` revision carrying the revision number, canonical
   entry text and a member deep link. The pin is preserved.
2. Publication outcomes use the contract's rejection record. Request a withdrawn pin as a
   permitted member, an unknown association, a publication the caller cannot read and a reference
   while the resolver is down. Observe `revision_withdrawn`, `reference_unresolved`,
   `reference_unresolved` and `reference_unavailable` as `{outcome: rejected, code}`, with no
   document-derived field.
3. Validate and resolve operations accept and return contract records with plan 8's
   scalar-offset and ambiguity rules. Repeat plan 8's capture and resolution cases (repeated
   quotes, moved and missing passages, hidden text, a non-BMP character, browser UTF-16 offsets
   submitted as scalar offsets) through the new operations and compare outcomes.
4. Authorization matches the existing discussion-source routes, and a guest share grants no
   discussion access. Call each operation as a permitted member, a revoked member and a guest
   share holder. Only the member succeeds, and the others receive `reference_unresolved`.

## Timing and consumer

Danwa IR-8 is proposed. Build against the protocol document Danwa publishes under IR-8. The
shape above is the request, not yet Danwa's published interface. Kikan needs this before
Milestone 2 of
`mori://shinzui/kikan/plans/52-prove-inline-discussions-on-project-associated-hanmoto-publications`,
which also waits on the member viewer
(`mori://shinzui/kikan/okf/improvement-requests/concepts/IR-18`) and the production association
lookup that plan 8 still has open. How member credentials reach Hanmoto through Danwa belongs to
Danwa's member authorization under
`mori://shinzui/danwa/okf/improvement-requests/concepts/IR-3`.
