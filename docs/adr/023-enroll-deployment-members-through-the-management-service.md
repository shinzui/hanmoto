# ADR 023. Enroll deployment members through the management service

Status accepted, 2026-12-30. Verified against mori://shinzui/en at `ac85e1c`
by [the acceptance script](../../tests/acceptance/membership.py).

## Context

Hanmoto requires deployment membership at sign-in and when a role is granted.
Operators wrote that membership directly into En, which took a second
credential and knowledge of the schema. Linking a team to the policy was
documented as admitting its members, but `can_access` matched only the team
object itself, because En does not expand an object into its members.

[ADR 005](005-gate-management-on-publication-authority.md) reserves the
read-write En credential for the management workload.

## Decision

Enroll people through the management API and the CLI. The server holds the En
credential and writes the `member` relationship. Enrollment is an idempotent
set operation, so it takes no operation key and has no journal.

Give enrollment its own authority. `can_enroll` accepts the people-only
`enroller` relation and administrators. An enroller cannot read or manage
publications. The same authority is required to check another person's access.

A team link grants access. `team_access` is `team->member`, and `can_access`
includes it. `direct_access` and `team_access` name the two bases, following
the `direct_*` pattern of
[ADR 010](010-administer-publications-through-an-inherited-en-policy-relation.md).
Enrollment always leaves a direct membership, including for a person who
already has team access, so the access survives a change to the team.

A route that depends on a permission newer than a deployment's schema must
first pass a single `/v1/check` for it. En rejects an unknown permission
there, and Hanmoto answers a retryable 503. `/v1/batch-check` reports the same
permission as a denial, which would produce a wrong answer with status 200.

## Consequences

Load the schema before the server. Until then only the member routes fail.
Loading it admits every person and agent on every linked team, so operators
review those links first.

Hanmoto validates the form of an ID and does not look up the account.
Operators verify IDs with their owners. Enrollments appear only in the API's
log. Removing members, enrolling agents and teams, and granting `enroller`
remain En operations.

En deployments must accept batches of 300 pairs. Within this repository,
"membership" also names a publication's place in a collection
([ADR 022](022-share-roles-across-publications-through-an-en-collection-relation.md)).
Deployment membership uses the words "enrollment" and "member access" in code
and in the API.
