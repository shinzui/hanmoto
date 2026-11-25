# Bind object operations to generations

## Status

Accepted.

## Context

A publication is visible only after verified content and its canonical manifest
are present. Retries and cleanup can run alongside other storage operations.

## Decision

Separate the reader that streams manifests and blobs from the writer that stages,
promotes, and deletes objects. Use typed object keys derived from digests and
identities. Author-supplied paths stay inside manifests.

The filesystem stores a generation header and payload in one immutable file.
Create and promotion publish the file by an atomic hard link. A copy checks its
source generation while holding the same per-object lock used by deletion.
Readers see payload bytes without the header. Cleanup checks the generation
before removing a file.

Reserve the revision and upload identities in PostgreSQL before writing objects.
Hold the publication lock and ordered digest locks through the domain commit.
The sweep holds the same digest lock while rechecking references and deleting.
Record committed publication state, the retry receipt and private text map in
one database transaction. A manifest may exist before that transaction commits.
Only a committed revision can receive a view grant.

Withdrawal and erasure remove access in the domain transaction and queue exact
manifest generations for deletion. Return a pending cleanup outcome if storage
cannot remove the manifest immediately. Retry from the queue while preserving
the original mutation receipt.

The GCS adapter uses bucket generation preconditions for insert, download,
rewrite and delete. For direct uploads, the workload asks IAM Credentials to
sign a short-lived V4 PUT bound to one staging key, its exact byte count and
generation zero. The SDK's ADC token store supplies the signing credential.
The publisher still verifies the resulting generation before promotion.
Selecting GCS in the API enables signed staging uploads through Unkai's
workload credentials. The gateway opens its own read-only SDK environment
for the same bucket.

## Consequences

Readers can distinguish missing data, invalid data, and an unavailable store.
A stale cleanup cannot remove a later upload at the same key. The GCS adapter
must provide the same conditional behavior using bucket generations.
