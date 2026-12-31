# ADR 005. Gate management on publication authority

Status accepted, 2026-11-25.

## Context

People and agents can authenticate directly to standalone Hanmoto through
Shomei. The optional Kikan front door can forward identity with an En proof. Publication ownership has to outlive
the agent that first published the page. A relationship write can succeed even
when the service loses its response.

## Decision

Require a verified caller and enforce permission against the publication and
action. A forwarded proof must bind the same principal, audience, schema,
expiry and target. A fresh decision is required for mutations, direct calls and
decisions outside the proof scope. En lookup supplies the only identifiers
eligible for title projection or paging. The revision lookup checks current and
label eligibility before relying on ordinary view permission.

Provision ownership using verified subjects and the configured En policy. In
Kikan, use Meibo for accountable agent ownership. Reserve each creation intent
in PostgreSQL before applying ownership tuples. Expose the publication after
its initial relationships are established. Journal role changes before the provider mutation, use a
stable key on retry, and reconcile an unfinished mutation before the next role
operation. Serialize creation, role changes and erasure for one publication.
Commit the ownership fact and role journal result in one transaction.

Use the [standalone En schema](../../config/publication.en) to separate creation
authority from the roles on an existing publication. En checks the
`publication_policy:hanmoto` object for creation and the concrete publication for
subsequent actions. The management adapter uses fully consistent checks and
paged lookups. It applies relationship additions and deletions in a single
En batch so an owner transfer is atomic and replayable. Only the management
workload holds the read-write En credential.

At the standalone identity boundary, require verified session provenance when
assigning a person or agent role. A Shomei subject and session ID alone can
identify either a person or a service account’s backing user. Introspect
against the configured issuer on each standalone management request. En
registers person and agent subjects separately and assigns the agent exactly
one active accountable person before it can own new publication work. A
service delegation uses the verified actor’s agent authority. Hanmoto retains
its session ID and stores both the verified actor and represented user for audit.

## Consequences

The managed server can surface a dependency outage without disclosing
publication metadata. The local fixture exercises the typed authority
boundary. A standalone En deployment loads the publication schema and seeds
creation authority for its authorized subjects. The Shomei verifier contract
is tracked by mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1.
Forwarded proofs and the directory read belong to the Kikan integration. See
mori://shinzui/kikan/docs/architecture-atlas,
mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6 and
mori://shinzui/meibo/docs/initial-spec.

[ADR 010](010-administer-publications-through-an-inherited-en-policy-relation.md)
adds inherited standalone administrator permissions through the En policy.

[ADR 023](023-enroll-deployment-members-through-the-management-service.md)
enrolls deployment members through this service under a separate permission.
