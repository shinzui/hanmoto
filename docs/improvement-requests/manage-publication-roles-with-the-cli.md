---
type: Improvement Request
title: Manage publication roles with the Hanmoto CLI
description: Let publication managers grant, verify, and revoke named access from the CLI using Hanmoto's existing publication role API.
timestamp: "2026-12-25T16:15:28Z"
generated:
  by: codex-cli/gpt-6
  at: "2026-12-17T17:35:56Z"
requestId: IR-6
status: completed
completedAt: "2026-12-25T16:15:28Z"
resolution: "EP-38 added role commands. The CLI acceptance suite checks both refused grants, unchanged assignments and one audit entry on replay (AC-3 and AC-4). EP-39 verified with real Shomei and En that the recipient could load the publisher’s original revision after a grant, disappeared from the Viewer listing on revocation and received 403 on the next grant request (AC-1 and AC-2). An unenrolled Shomei person was refused with enrollment guidance (AC-3). See tests/acceptance/interface-workflows.py and hanmoto-server/test/CliAcceptance.hs."
targetPlan: mori://shinzui/hanmoto/plans/38-manage-collections-and-roles-from-the-hanmoto-cli
origin: mori://shinzui/hanmoto/packages/hanmoto-client
acceptanceCriteria:
  - id: AC-1
    statement: An authorized manager can grant Viewer to an enrolled person on a specific publication using their verified Shomei principal ID and the CLI's existing authentication.
    verification: Grant Viewer from the CLI and confirm the recipient can open the original link to the current revision while signed in as themselves.
  - id: AC-2
    statement: A manager can list role holders and revoke a direct Viewer assignment from the CLI.
    verification: List Viewers and find the new assignment, revoke it, then confirm it is absent and a fresh request by the recipient for the original link is denied when no other role grants access.
  - id: AC-3
    statement: Role commands preserve server authorization and make a failed grant actionable.
    verification: Try granting access as a caller without management permission and as a manager targeting a person without Hanmoto membership. Both calls fail with a nonzero exit status, leave role assignments unchanged, and provide guidance on the relevant permissions and membership requirements.
  - id: AC-4
    statement: A caller can safely retry the same role mutation using the same operation key.
    verification: Repeat the same grant with the same operation key and confirm one direct assignment and one recorded role change.
---

# Manage publication roles with the Hanmoto CLI

## Context

An owner can publish a revision and get its pinned link from the CLI. To make that same link
readable by a particular Labs colleague, the owner has to use the web console or call the
management API directly. The CLI's `share` commands manage guest links. The named recipient
opens a member link with their own Labs account and needs Hanmoto membership and a publication
role. In the observed Labs case, the console returned a generic permission denial until the
recipient was enrolled as a Hanmoto member.

## Requested change

Expose the existing publication role read and mutation routes through the CLI. A publication
manager should be able to grant and revoke a role for an explicit principal and list holders of
a role for the publication. Use the selected server profile and the existing caller credentials,
and preserve the API's idempotency and authorization checks.

Document how to obtain and verify a recipient's Shomei principal ID. Explain how to check the
caller’s management permission and the recipient’s Hanmoto membership when a grant fails.
Enrollment remains an operator action. The named-sharing workflow uses the original member link.
