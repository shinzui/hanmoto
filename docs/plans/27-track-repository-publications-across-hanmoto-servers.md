---
id: 27
slug: track-repository-publications-across-hanmoto-servers
title: "Track repository publications across Hanmoto servers"
kind: exec-plan
created_at: 2026-12-04T21:15:18Z
intention: "intention_01m91e15p6ezz905efvxesshe7"
master_plan: "docs/masterplans/5-publish-to-multiple-hanmoto-servers-with-personal-sign-in.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-12-04T21:15:18Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-04T21:52:05Z
      mode: "implement"
      note: "Implement Git worktree publication bindings and persistent publish intents"
---

# Track repository publications across Hanmoto servers

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

Two engineers can publish successive revisions of a repository document on the same server. The same input can also have a distinct publication on another server. Changing an alias or switching profiles cannot accidentally overwrite either publication.


## Progress

- [x] M1. 2026-12-04. Two disposable deployments assigned different publication IDs to the same input. A collaborator updated the committed binding from a fresh clone with a different alias. A retargeted alias required an explicit binding.
- [x] M2. 2026-12-04. The repository journey interrupted create and publish replies across CLI invocations, checked the original account and digest, rejected a stale base and recovered a committed revision after a local mapping failure. Drafts preserved current.


## Surprises & Discoveries




## Decision Log

2026-12-04. Store normalized management endpoint identity alongside each publication and last accepted current revision. Local aliases need not match across team members. A binding can verify identity; it has no authority to choose a network destination.


## Outcomes & Retrospective

The repository acceptance test uses real Hanmoto, Shomei, En and PostgreSQL for both deployments. Private state under each Git worktree carries the operation keys across runs. The CLI merges the server-acknowledged current revision into the versioned mapping and keeps both state files out of published bundles.




## Context and Orientation

Begin after [named server configuration](25-configure-named-hanmoto-servers-with-settei.md) supplies the selected target. Use an explicit token file for independent tests; integrate [personal sign-in](26-sign-in-to-a-selected-hanmoto-server-from-the-cli.md) for the final journey. `execute` in `hanmoto-client/app/Main.hs` currently allocates a fresh ID when `--publication` is absent, creates the publication, prepares an upload and commits it with an optional expected current revision. `hanmoto-client/app/Bundle.hs` reads a file or a directory tree. The server stores an operation receipt against actor, publication, key and request intent, and atomically checks the current revision during append. [Revision receipts](../adr/003-commit-revision-facts-and-receipts-together.md) · [Canonical bundle bytes](../adr/002-canonical-manifest-bytes.md)


## Plan of Work

M1. In a Git worktree offer to remember a new publish target on first use. Store version 1 of `hanmoto.publications.json` at the root with one entry per normalized repository-relative input path and normalized management base URL. Each entry contains those two fields, the stable publication ID and last acknowledged current revision. Keep routing, issuer, tokens and account selection in the user configuration. Resolve the target first, then look up the path and endpoint pair. Two users' different local aliases for the same endpoint must match the same binding. If a path already has entries only for other servers, display the old and selected endpoints and require deliberate creation/adoption of the extra binding. Never silently retarget or overwrite one. For a new untracked path, offer a one-off publish as well. Outside a worktree keep one-off behavior. For adoption, read the explicit `--publication` on the selected server, show title, endpoint and current revision and confirm before mutation. Reject a conflicting explicit ID on a bound path.

For updates print the intended target and revision on stderr. Pass the committed base as `--expected-current`, preserve the existing result shape, then write the server-confirmed current revision to the mapping. Preserve current for draft operations. Print which mapping file to commit. Keep the mapping and any pending state out of bundles, including a publish of the repository root. Validate the version, unique keys and paths before writes. Verify use from nested directories.

M2. Keep private in-flight state under the Git worktree's private metadata. Record target, subject, input digest, create/publish operation keys, reserved publication ID, expected current and intent before network mutation. Record upload ID once assigned. Serialize overlapping local operations and atomically merge successful changes to the file so independent updates survive. On an ambiguous response resume or reconcile the original operation under its original identity. Leave conflicting or failed revisions available for inspection. Explain how to review history and deliberately supply the current base with the existing `--expected-current` option. Between fresh clones, commit the initial binding before asking colleagues to publish.


## Concrete Steps

From the Hanmoto root extend `hanmoto-server/test/CliAcceptance.hs` and its command driver. Run:

```bash
nix develop -c just cli-publish-test
nix develop -c just publish-recovery-test
```

In a disposable Git repository containing `report.html`, using the installed candidate and the two test profiles, run:

```bash
hanmoto --server staging publish report.html
git add hanmoto.publications.json
git commit -m 'docs: track report publication'
hanmoto --server production publish report.html
```

Remember the first binding and explicitly accept the second. Observe different endpoints and IDs, then change the content and update only staging.


## Validation and Acceptance

A colleague with publish rights and a different local alias can update the committed staging binding from a fresh clone. The production revision stays unchanged. Retargeting a profile cannot reuse the old ID. Identical input appends nothing. Two distinct edits based on one revision yield one winner, and a failed precondition leaves the loser’s binding intact. Simulate an interrupted create, a lost publish response, an account change, a failed mapping write and simultaneous updates to different keys. Each retry either recovers the original publication and revision or stops with the exact target needing attention.


## Idempotence and Recovery

Derive network authority exclusively from the locally selected profile. Preserve pending keys across restarts and compare endpoint, original actor and input before replay. A changed working file or user must reconcile the old intent first. Never use a retry to silently adopt the latest remote revision. A server move requires deliberate adoption on the new endpoint.


## Interfaces and Dependencies

Consume the normalized endpoint and verified actor from the request context. Keep repository state distinct from Settei configuration inputs. Publish receipts and `current_conflict` are existing server contracts. Use fixtures in `hanmoto-server/test/CliAcceptance.hs` and the existing storage recovery suite before considering API changes.
