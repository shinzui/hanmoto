# Canonical manifest bytes

## Status

Accepted.

## Context

The publishing client, storage writer and content gateway share one content
identity. Transformations such as sorting files or normalizing equivalent
Unicode paths must produce the same digest. A future change to upload limits
must preserve access to older revisions.

## Decision

Use UTF-8 JSON without whitespace around separators or a trailing newline.
The manifest object contains `entryPath` then `files`. Each file object contains
`mediaType`, `path`, `sha256`, and `size` in that order. Strings use JSON escaping
with non-ASCII characters written as UTF-8. Sizes use decimal unsigned integers.
Digests use 64 lowercase hexadecimal characters. Media types are lowercase
ASCII type/subtype tokens and the entry document is declared `text/html`.

NFC-normalize relative paths, reject empty or dot segments, control characters,
and backslashes. Reject duplicate normalized paths and sort files by normalized
path in Unicode order, preserving case. Default the entry to `index.html` and
require it to name a declared file. The SHA-256 of these exact bytes identifies
the revision content. Publication, revision and share identities use the
`pub`, `rev` and `share` TypeID prefixes.

Enforce configured count and byte limits when accepting a proposed manifest.
Check the structure and exact canonical bytes when reading stored manifests.

## Consequences

CLI, storage and gateway code share the same codec and bundle fixture under
`hanmoto-core/test/fixtures/manifest-bundle/`. Content transformations performed
for viewing are outside the original manifest. Changing the canonical encoding
requires a versioned format and a way to continue verifying retained revisions.
