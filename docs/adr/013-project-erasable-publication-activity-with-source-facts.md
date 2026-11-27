# ADR 013. Project erasable publication activity with source facts

Status accepted, 2026-11-27.

## Context

Managers need one activity feed across revision commands, share changes and
role changes. Those sources commit in separate paths. Erasure must remove
their descriptive activity along with the other private projections under
[ADR 003](003-commit-revision-facts-and-receipts-together.md).

## Decision

Write a single activity projection in the transaction that commits each event,
share fact or role journal completion. Give each row a source key unique
within the publication so retries and backfill converge on one entry. Use the
order of recorded time descending and activity identity ascending.

Erase the old activity in the erasure transaction and retain one erasure
entry. Exclude share credentials, digests and notes from activity. Authorize
access to the feed with the publication's En manage permission.

Backfill from the locked publication stream, share facts and completed role
journal. Historical retitle entries carry the date and actor. The service
retains the current title and has no historical title value to restore.

## Consequences

The management API can filter and page activity independently of source
storage. Operators can repeat the backfill on a migrated deployment, and
a repeated run preserves the already recorded projection entries.
