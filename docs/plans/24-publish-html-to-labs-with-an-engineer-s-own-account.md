---
id: 24
slug: publish-html-to-labs-with-an-engineer-s-own-account
title: "Publish HTML to Labs with an engineer’s own account"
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
---

# Publish HTML to Labs with an engineer’s own account

**Superseded and delivered on 2026-12-04.** [MasterPlan 5 — Publish to multiple Hanmoto servers with personal sign-in](../masterplans/5-publish-to-multiple-hanmoto-servers-with-personal-sign-in.md) delivered this workflow under the same Rei intention. All four child plans (25–28) are complete. This historical entry has no remaining implementation milestones.

Labs uses an operator-provided server profile. With the local profile named `labs`, engineers can run `hanmoto --server labs publish report.html`, sign in through their browser, and save the publication binding in `hanmoto.publications.json` for subsequent revisions. [Publishing guide](../user/publish-and-revise.md)

In the live pilot, the publisher used their own Labs account, which had deployment administrator access, to create revision 1. A second invocation reused the saved login and Git binding to publish revision 2. After Labs promoted `hanmoto-00007`, an ordinary member with Viewer access opened the current link and saw revision 2 and its stylesheet in Chromium and WebKit. Labs returned 403 after the Viewer grant was removed. A separate disposable deployment verified publishing with a creator account. [Acceptance record](../acceptance/2026-12-04-multi-server-publishing.md)
