---
type: Improvement Request
title: Manage deployment membership with the Hanmoto CLI
description: Let authorized operators enroll people and check their effective membership on any Hanmoto deployment through its configured server profile.
timestamp: "2026-12-31T01:41:00Z"
generated:
  by: codex-cli/gpt-6
  at: "2026-12-18T19:25:42Z"
requestId: IR-7
status: completed
completedAt: "2026-12-31T01:41:00Z"
resolution: "EP-34 added members add and members check, the member routes and the enroller grant. tests/acceptance/membership.py verified all four criteria on two standalone deployments with real Shomei and En: enrollment without an En key on one deployment only (AC-1), direct, team and absent access agreeing with sign-in (AC-2), a publication owner refused and an enrolled person still needing separate grants (AC-3), and per-person outcomes with one membership each after a retry (AC-4). The Labs rollout is separate."
targetPlan: mori://shinzui/hanmoto/plans/34-manage-deployment-membership-with-the-hanmoto-cli
origin: mori://shinzui/hanmoto/packages/hanmoto-client
acceptanceCriteria:
  - id: AC-1
    statement: An authorized operator can enroll one or more people by verified Shōmei user ID on the selected deployment using the CLI's existing sign-in.
    verification: Use two configured standalone deployments with separate authorization data. Enroll two people on one deployment without supplying an En key to the CLI. Confirm they can sign in there and their membership on the other deployment is unchanged.
  - id: AC-2
    statement: The membership check reports effective Hanmoto access and distinguishes direct membership from access through a team.
    verification: Check a direct member, a person whose access comes through a team, and a person with neither grant. Compare the results with the deployment's sign-in eligibility checks.
  - id: AC-3
    statement: The server limits enrollment to operators with deployment-level authority and enrollment grants only deployment membership.
    verification: Attempt enrollment as a publication owner without deployment-level enrollment authority and confirm the server rejects it. After an authorized enrollment, verify that the recipient still needs a separate role to open a private publication and separate permission to create publications or administer the deployment.
  - id: AC-4
    statement: Batch enrollment reports a result for each person and can be safely retried.
    verification: Submit a batch with an enrolled person, a new person, and a malformed ID. Confirm the CLI identifies each outcome and exits nonzero for the invalid input. Retry the valid entries and confirm that each direct assignment appears at most once.
---

# Manage deployment membership with the Hanmoto CLI

## Context

Hanmoto checks deployment membership when a person signs in and when a publication manager
grants that person a role. Today an operator enrolls people by writing the `member` relationship
on `publication_policy:hanmoto` through the deployment's En API. That requires a separate
credential and knowledge of the authorization schema. When a role grant fails, the publication
manager can see a permission error even though their own management permission is valid.

## Requested change

Provide commands such as `hanmoto --server <profile> members add <user-id>…` and
`hanmoto --server <profile> members check <user-id>`. Use the selected server profile and the
CLI's existing authentication. Have the Hanmoto server enforce deployment-level enrollment
authority and apply membership through its configured authorization provider. For batch adds,
report which people were enrolled, already had access, or could not be enrolled.

Accept verified Shōmei `user_…` IDs so the workflow also works on a standalone deployment
without a directory integration, a hosting platform CLI, or a Kubernetes port-forward.
Document how operators verify IDs, interpret membership checks, and recover from a failed
enrollment. [IR-6](manage-publication-roles-with-the-cli.md) covers the publication manager's
subsequent role grant.
