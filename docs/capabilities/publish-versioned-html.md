---
type: Capability
title: "Publish versioned HTML"
description: "Publish verified HTML bundles as immutable revisions and control which revision readers see as current."
capabilityId: CAP-1
tags: ["publishing", "revisions", "cli"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-core
  - hanmoto-api
  - hanmoto-server
  - hanmoto-client
interface:
  - "hanmoto publish"
  - "hanmoto revisions"
  - "hanmoto current set"
  - "/v1/publications/{publication}/publish"
evidence:
  - kind: test
    resource: hanmoto-server/test/CliAcceptance.hs
    proves: "Publishes single files and directories, exercises exact retry and preconditions, and rolls back current."
  - kind: test
    resource: hanmoto-core/storage-test/PublishRecoveryTest.hs
    proves: "Exercises verified upload, publish recovery, withdrawal, and shared-blob cleanup."
  - kind: test
    resource: hanmoto-core/storage-test/GcsTest.hs
    proves: "Checks GCS object preconditions and IAM signing requests through the SDK fixture."
---

# Publish versioned HTML

Publish one HTML file or a directory bundle. Hanmoto verifies the manifest and uploaded bytes before exposing an immutable revision. The CLI returns the publication and revision IDs, sequence, digest, and a pinned viewer URL. Keep older revisions addressable while moving current forward or rolling it back with an explicit precondition.

Filesystem storage has end-to-end evidence. GCS object operations and IAM signing have transport fixtures. Live signed upload using deployed workload identity remains a deployment check. [Publishing guide](../user/publish-and-revise.md) · [Deployment plan](../plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md)

## Evidence

- Publishes single files and directories, exercises exact retry and preconditions, and rolls back current. [CliAcceptance.hs](../../hanmoto-server/test/CliAcceptance.hs)
- Exercises verified upload, publish recovery, withdrawal, and shared-blob cleanup. [PublishRecoveryTest.hs](../../hanmoto-core/storage-test/PublishRecoveryTest.hs)
- Checks GCS object preconditions and IAM signing requests through the SDK fixture. [GcsTest.hs](../../hanmoto-core/storage-test/GcsTest.hs)
