# ADR 010. Administer publications through an inherited En policy relation

Status accepted, 2026-11-27.

## Context

Deployment administrators need to manage publications and view content through
the same En-backed route boundary as other callers. Existing publications
predate the deployment policy link.

## Decision

Grant administrator authority in En through the `administrator` relation on
`publication_policy:hanmoto`. Grants may name a person or a team's
`administrator_member` userset. That userset accepts people only. The
ordinary team membership relation continues to support people and agents.

Each publication links to the policy. En resolves inherited view, history,
manage, erase and share permissions through the link. Publishing and share
redemption continue to rely on their existing direct grants. The
`direct_*` permissions preserve the original publication roles as a
separate basis for authorization and audit decisions.
Publication and collection listings and collection suggestions use
`direct_view` for `relation=granted` to exclude administrator inheritance.

Creation writes the policy link in the same En batch as ownership, then
records the successful link in the projection transaction. On startup the
standalone service reconciles missing links for existing active and archived
publications with repeatable En writes and a PostgreSQL completion marker.

Authorize deployment-wide reads against `can_administer` on the policy.
They page the complete publication catalog and the policy’s current
administrator relationship. Erased entries contain tombstone data.

Mark mutations administrative when they rely on an inherited permission.
Audit an inherited view grant with its actor and revision before returning
the grant. Include a history permission in that decision when opening a
revision requires history access. Preserve the permitted publication
lifecycle and the existing content-origin restrictions.

## Consequences

En check and lookup both recognize administrators without a Hanmoto bypass.
Administrator setup requires provisioning in En. The standalone schema
rollout precedes the Hanmoto server rollout.

[ADR 022](022-share-roles-across-publications-through-an-en-collection-relation.md)
extends ordinary authority to collection roles and preserves administrator attribution.
