# ADR 019. Bind CLI state to the selected deployment

Status accepted, 2026-12-04.

## Context

One Hanmoto binary can use operator-defined deployments. The same file may
represent different publications on two deployments. Multiple deployments can
also share a Shomei issuer, and a repository can move between workstations.

## Decision

Resolve the management target from the user's selected profile or explicit
direct settings before opening a credential store or reading repository
bindings. The target identity is the normalized management base URL including
its deployment path. Local aliases can change independent of that identity.

Index the active personal login by target, issuer, client registration and the
verified account. Use Shomei's public native client and fixed loopback callback.
Keep refresh credentials in the desktop credential store and access tokens in
process memory. Serialize a rotating credential's exchange across aliases and
record that it is in flight before sending it. Require the original account to
recover an uncertain exchange. The management session endpoint verifies the
person before using the token for publication. [Shomei interactive sessions](mori://shinzui/shomei/okf/adrs/concepts/ADR-1)

Key the committed publication mapping by repository-relative path and target
identity. The mapping supplies the publication and expected current revision
after selection. Keep the operation keys, actor, manifest digest and upload
identifier in private worktree state. Recover interrupted operations through
the server's existing operation receipts. [Revision receipts](003-commit-revision-facts-and-receipts-together.md)

When creating a publication, include the optional [collection](022-share-roles-across-publications-through-an-en-collection-relation.md)
in the private intent. A missing field means no collection in older records.
Only a definitive refusal of the initial collection create request can clear
that pending item on collection grounds. A lost response can follow a commit.
Keep both keys and the publication ID on an uncertain retry. Replay the
creation receipt without restoring a link removed since creation.

## Consequences

An alias can be shared or renamed without migrating its state. A different
destination requires an independently configured login and deliberate binding.
The management authority and revision conflict checks remain on each
deployment.
