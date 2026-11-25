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

## Consequences

The managed server can surface a dependency outage without disclosing
publication metadata. The local fixture exercises the typed authority
boundary. Standalone binding requires Shomei and the En publication schema.
Forwarded proofs and the directory read belong to the Kikan integration. See
mori://shinzui/kikan/docs/architecture-atlas,
mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6 and
mori://shinzui/meibo/docs/initial-spec.
