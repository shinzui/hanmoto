# ADR 022. Share roles across publications through an En collection relation

Status accepted, 2026-12-25. The
[authorization tests](../plans/35-inherit-publication-roles-from-an-en-collection-relation.md)
ran against mori://shinzui/en at `7ba0a8ef750ac697f145270dfd4a5bef41916fbb`.
Lookup exhausted 1,000 collected publications in 14 ms on a local instance.
The adapter returned the same set in 128 ms across ten requests.
Storage, membership recovery and the [live provider journeys](../../tests/acceptance/interface-workflows.py)
were verified on 2026-12-25. Install the collection schema before deploying
the server. With the previous schema, collection creation and listing fail
closed while publication operations continue to work.

## Context

A team needs access to a group of publications, including future additions.
The [initial specification](../initial-spec.md) left the parent object open
in §7.1 and §12.
[ADR 005](005-gate-management-on-publication-authority.md) assigns decisions
to En. PostgreSQL records intent and completion. An interrupted move can
therefore leave the two systems describing different collections.

## Decision

A publication may link to one collection. En adds the collection's ordinary
permissions to local grants inside the publication's direct permissions,
including publishing through the collection's `can_publish`. This preserves
[administrative attribution](010-administer-publications-through-an-inherited-en-policy-relation.md).
A collection owner manages member publications. Publication ownership,
transfer, erasure and the owned filter remain local. Creation in a collection
requires creation and contribution authority. A move requires management
of the publication and contribution to the target. Removal requires management.

Use a unique publication membership row. Hold the affected collection locks
shared in identifier order before the publication role lock. Deletion takes
the collection lock exclusively. If a pending join, move or removal names
that collection, return 409 `collection_conflict` and release the lock
without reserving deletion. The worker can then finish the pending change.
Once reserved, deletion excludes new membership changes.
It releases publications and removes collection metadata and prior activity.
It never erases publications. After releasing the En links, use PostgreSQL
membership rows to identify all released publications, including links
removed before a lost response. Retain the tombstone, one deletion entry
and the initiating actor’s receipt. The recovery pass locks and rechecks
the original pending deletion before resuming it.

Authorize each inherited role page freshly against the same stable membership
used to query En. Withhold results while membership is unresolved. Otherwise
a new manager could read the previous collection's principals. Recheck
management after applying any pending role change. Match a caller's exact
journaled request before requiring authority that the change itself removed.
A replay returns only that caller's recorded result. Bind the operation kind
and payload to the key so another action cannot count as a replay.

Erasure commits the removal of membership and a durable En unlink job with
the publication tombstone. Attempt the unlink immediately and retry unfinished
jobs in the background. This avoids revoking access to a live publication on
a failed erase. Retain the [erasure boundary](013-project-erasable-publication-activity-with-source-facts.md)
while cleanup runs. Never restore links from a stale snapshot.

A membership change advances the update time on each affected collection.
The publication keeps its event-derived update time. Use its collection
activity to trace moves. Creation and movement use distinct activity keys
because their request journals allow the same operation key. Read titles
only after checking collection visibility, even for a direct publication
viewer.

## Consequences

Load the schema before the server and migrate storage before enabling writes.
En does not enforce cardinality. Operators must use the management API to
change membership. Listings pay for the expanded visible set. An interrupted
operation can delay deletion until recovery succeeds. A previously issued
[content grant](006-bind-view-grants-to-isolated-origins.md) retains its
normal expiry. Removing membership affects fresh authorization decisions.
