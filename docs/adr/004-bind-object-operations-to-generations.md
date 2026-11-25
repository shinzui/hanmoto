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

## Consequences

Readers can distinguish missing data, invalid data, and an unavailable store.
A stale cleanup cannot remove a later upload at the same key. The GCS adapter
must provide the same conditional behavior using bucket generations.
