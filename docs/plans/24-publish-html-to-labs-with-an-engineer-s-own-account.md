---
id: 24
slug: publish-html-to-labs-with-an-engineer-s-own-account
title: "Publish HTML to a selected Hanmoto server with an engineer’s own account"
kind: exec-plan
created_at: 2026-12-04T21:05:51Z
intention: "intention_01m91e15p6ezz905efvxesshe7"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-12-04T21:05:51Z
  revisions:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-12-04T21:19:11Z
      mode: "update"
      note: "Superseded by MasterPlan 5 and its four portable publishing work streams."
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-05T06:45:56Z
      mode: "update"
      note: "Record delivery through MasterPlan 5 and link the live Labs acceptance evidence."
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-12-06T21:42:15Z
      mode: "update"
      note: "Describe the portable publishing workflow, record independent deployment evidence and identify Labs as the historical pilot."
  reviews:
    - model: "gpt-6.2-astra"
      harness: "codex-cli"
      at: 2026-12-06T21:41:55Z
      verdict: "comments"
      note: "Delivery is supported. The historical summary foregrounds Labs and omits the two-deployment isolation evidence."
---

# Publish HTML to a selected Hanmoto server with an engineer’s own account

## Purpose / Big Picture

An engineer can publish HTML to an independently operated Hanmoto server using their own account. The operator supplies the management endpoint, sign-in issuer, public client ID and registered browser callback. The engineer gives that profile a local name, such as `staging`. From a Git checkout containing `report.html`, the first command checks the configuration and the second opens browser sign-in on first use.

```bash
hanmoto --check-config
hanmoto --server staging publish report.html
```

An account with creator access can start a publication. Accept the prompt to remember it and commit `hanmoto.publications.json`. Publishing the edited file to the same server then creates a revision of that publication. A reader with Viewer access can open the returned current link to see the update. [Publishing guide](../user/publish-and-revise.md)

## Progress

- [x] 2026-12-04. MasterPlan 5 delivered named server configuration, personal sign-in, repository publication tracking and reader verification. All four child plans (25–28) are complete. The pilot and independent deployment checks are recorded below. [MasterPlan 5 and child plan registry](../masterplans/5-publish-to-multiple-hanmoto-servers-with-personal-sign-in.md#exec-plan-registry)

## Surprises & Discoveries

On the initial Labs release, WebKit could fetch the revision but received HTTP 403 when requesting access to the content. After Labs promoted `hanmoto-00007`, Chromium and WebKit both rendered revision 2 and its stylesheet for an ordinary Viewer. Removing the Viewer grant restored the 403. [Pilot and rollout evidence](../acceptance/2026-12-04-multi-server-publishing.md#labs-rollout-and-repeat-check)

## Decision Log

2026-12-04. MasterPlan 5 superseded this plan under the same intention. Labs served as the live pilot. Every deployment supplies its own profile, and the CLI selects the management endpoint before looking up credentials or publication bindings. The binding pairs the repository-relative path with that endpoint, so teammates can use different local names for the same server. [Deployment identity decision](../adr/019-bind-cli-state-to-the-selected-deployment.md)

## Outcomes & Retrospective

Two disposable deployments with independent databases, issuers and permissions assigned different publication IDs to the same file. A collaborator used another alias in a fresh clone to revise the first publication while the second kept its current revision. A disposable creator account published revision 1 and became its Owner. The live Labs publisher had deployment administrator access and reused their personal login and binding for revision 2. This closes Plan 24. [Multi-server acceptance record](../acceptance/2026-12-04-multi-server-publishing.md)

Revision (2026-12-06). Clarified the deployment-independent workflow and added the two-server acceptance evidence. The original filename and slug preserve existing references to the pilot plan.
