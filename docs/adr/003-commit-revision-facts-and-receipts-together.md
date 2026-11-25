# Commit revision facts and receipts together

## Status

Accepted.

## Context

Publication history must survive retry, a concurrent update to current, and
projection rebuild. An erasure must remove descriptive metadata even after replay.

## Decision

Use one Keiro stream per publication. The generated transducer owns the lifecycle.
The application checks revision membership, expected current, and operation
identity against a versioned projection. Use Keiro's controlled append to commit
the projection, blob reference rows, erasable metadata, and the receipt with the
event. Recheck the publication version in the append transaction. Save a receipt
for identical content under the same version check without appending an event.

Bind a receipt to the publication, actor, operation key, and request intent. Record
the original response. Keep publication descriptions, label names, revision
messages, source provenance, and withdrawal reasons in removable PostgreSQL rows.
Erase those rows and previous receipts with the erasure event. Rebuild projection
rows from the full, locked stream and retain only the tombstone after erasure.

## Consequences

Storage coordination can retry a verified publish using the original operation key
after the current revision changes. Workers can use the committed blob reference
rows to distinguish referenced content from reclamation candidates. Future public
events have their own mapping and privacy contract.
