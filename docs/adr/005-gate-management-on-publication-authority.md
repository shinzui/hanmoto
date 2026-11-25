# ADR 005. Gate management on publication authority

Status accepted, 2026-11-25.

## Context

Service callers can arrive through the front door with two credentials or call
directly with a machine or delegation token. Publication ownership has to outlive
the agent that first published the page. A relationship write can succeed even
when the service loses its response.

## Decision

Require a verified caller and enforce permission against the publication and
action. A forwarded proof must bind the same principal, audience, schema,
expiry and target. A fresh decision is required for mutations, direct calls and
decisions outside the proof scope. En lookup supplies the only identifiers
eligible for title projection or paging. The revision lookup checks current and
label eligibility before relying on ordinary view permission.

Reserve each creation intent in PostgreSQL before applying ownership tuples.
Publish the initial state after the accountable owner and editor relationships
are established. Journal role changes before the provider mutation, use a
stable key on retry, and reconcile an unfinished mutation before the next role
operation. Serialize creation, role changes and erasure for one publication.
Commit the ownership fact and role journal result in one transaction.

## Consequences

The managed server can surface a dependency outage without disclosing
publication metadata. The local fixture exercises the typed authority
boundary. Binding the executable requires the released publication schema
and directory read. See
mori://shinzui/kikan/docs/architecture-atlas,
mori://shinzui/kikan-en/okf/improvement-requests/concepts/IR-6 and
mori://shinzui/meibo/docs/initial-spec.
