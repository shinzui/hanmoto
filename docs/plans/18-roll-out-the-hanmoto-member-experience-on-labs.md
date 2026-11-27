---
id: 18
slug: roll-out-the-hanmoto-member-experience-on-labs
title: "Roll out the Hanmoto member experience on Labs"
kind: exec-plan
created_at: 2026-11-27T21:20:18Z
intention: "intention_01m8fe87rfejhvtr4m9bk1frsr"
master_plan: "docs/masterplans/3-make-hanmoto-usable-for-labs-members.md"
provenance:
  created_by:
    model: "gpt-6.2-sol"
    harness: "codex-cli"
    at: 2026-11-27T21:20:18Z
---

# Roll out the Hanmoto member experience on Labs

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).

## Purpose / Big Picture

Ship the standalone member experience on Labs and verify it with ordinary people. A reader can follow an existing link after normal Labs sign-in. Once the reader pilot passes, a member can find **Publications** in the Labs portal and a permitted author can publish, revise and share from the browser.

## Progress

- [ ] M1. A reviewed release baseline and enrollment procedure are ready for the reader pilot. They specify the exact En schema, database migrations, image, OAuth client and non-admin test roles.
- [ ] M2. The reader pilot proves passkey sign-in, return to the original deep link, and access denial with a second ordinary account on live Labs.
- [ ] M3. A regular member can get from the Labs portal to the catalog, publish a page, and share it with a member and a guest. Guest revocation and native publishing have live regression evidence.

## Surprises & Discoveries

## Decision Log

- 2026-11-27. Use a dedicated Shomei browser client and a visible portal link. Operators provision the client and initial roles once. Subsequent member visits use the normal Labs sign-in and En authorization.

## Outcomes & Retrospective

## Context and Orientation

Labs runs the API and viewer at `https://hanmoto.labs.topagentnetwork.net`, the guest shell at `https://hanmoto-share.labs.topagentnetwork.net`, and authored content on per-publication hosts under `hanmoto-content.topagentnetwork.net`. The recorded image `7767575` predates the management catalog and session routes. The newer repository API and En schema have disposable acceptance evidence. The running bucket, key set, workload identities, runtime database and release hook are declared in `nagare/`. The guide describes reviewing inventory changes and binding the private En tenant. The Labs Nagare context and approvals live in mori://tan/tan-ng-labs. [Deployment evidence](../acceptance/2026-11-26-labs-intranet-deployment.md) · [Nagare runbook](../user/deploy-on-nagare.md) · [Standalone schema deployment](../user/operate-standalone.md#deployment-administrators) · [Management acceptance](../masterplans/2-serve-a-publication-management-api-for-user-and-administrator-interfaces.md)

The Labs portal and app landing page are separate. The portal's ordinary-member navigation can link directly to Hanmoto, whose API already has its own Shomei and En checks. The generic portal site list reads Nagare host grants, so use an explicit portal entry and retain that list's current purpose. The public auth portal supports browser OIDC and the existing Labs session. See mori://tan/tan-ng-labs/docs/package-and-deploy-the-portal-at-the-intranet-apex-behind-login. The two platform ADRs lack artifact-level Mori handles. See mori://tan/tan-ng-labs, project-relative `docs/adr/0004-the-intranet-portal-is-a-backend-for-frontend-at-the-apex.md`, and mori://shinzui/nagare, project-relative `docs/adr/0040-the-auth-portal-origin-serves-shomei-s-oidc-endpoints-through-the-enforcer.md`. Hanmoto's local ADRs preserve its ordinary API permission checks and content boundary. [Authority](../adr/005-gate-management-on-publication-authority.md) · [Isolation](../adr/006-bind-view-grants-to-isolated-origins.md) · [Platform storage and keys](../adr/008-consume-platform-buckets-and-rotating-key-sets.md)

## Plan of Work

M1. Confirm the current Labs workloads and deployed schema before planning a change. Use `config/publication.en` as the Hanmoto schema source and review the target tenant update through the installed Labs Nagare workflow. Apply the newer schema before the image that writes policy links. Build the Linux image, include the member session migration and application configuration when available, and verify the PostgreSQL release hook and disposable upgrade from existing data. Record the ordered reviews, known-good revision and image references, and the documented operator recovery procedure. Verify an existing publication appears in the newer catalog before relying on it for onboarding.

Register a dedicated confidential Shomei browser client with its exact viewer callback and keep the issued secret in the app's Nagare secret store. Scope the browser configuration to the viewer host. Use the app's En tenant to enroll identified pilot principals as `person` subjects with ordinary `member` grants. Give one non-admin `creator` and ordinary publisher or manager permissions where applicable. Give one reader a view role on the pilot publication and keep a separate enrolled person without that role. The shared Labs En tenant workflow must resolve subjects from verified Shomei identities. Use existing team capabilities only once the chosen team and its membership are established in the Hanmoto tenant. Do not grant fleet administration as an onboarding shortcut.

M2. With the accepted viewer candidate, use the operator-reviewed deploy workflow to promote the service and release hook. Check existing IDs, native bearer access, isolated iframe and gateway readiness. Have a real Labs reader open a stable pinned link from a clean browser, use their own passkey and land on the original path with authored content loaded. Repeat with an existing Labs session and a different authenticated reader lacking permission. Record the outcome before announcing the portal entry.

M3. Stage the **Publications** link in ordinary navigation in mori://tan/tan-ng-labs. Its implementation is in the portal shell and landing page, with artifact-level URIs pending for the project-relative `web/apps/portal/src/shell/navigation.ts` and `web/apps/portal/src/routes/_shell/index.tsx`. Release with the portal's existing app deployment workflow. Enable it after proving the combined browser candidate with ordinary accounts. Update Labs-facing docs with the URL, how members get ordinary access, and how an access problem is handled. Record dated evidence under `docs/acceptance/` with image and app revision, roles as labels, and observed results. Omit personal bearer tokens and grant or guest URLs from evidence.

## Concrete Steps

From the Hanmoto root, run the disposable and configuration gates with the real-provider binary settings in [Operate standalone Hanmoto](../user/operate-standalone.md#verify). Run full browser publishing and sharing checks before the M3 candidate.

```bash
nix develop
just member-viewer-test
just member-publish-test
just member-share-test
just interface-test
just deployment-render-test
just docs-check
```

In the Labs operator shell, using the pinned toolchain and approvals for the Labs context, run these read-only checks before making a plan. Confirm the context is `intranet`, the target is the Labs cluster, the live probes answer 200, and no unexpected app revision is serving.

```bash
nagarectl context guard
kubectl get nodes
kubectl -n personal get ksvc hanmoto
curl -fsS https://hanmoto.labs.topagentnetwork.net/health/ready
```

Register the browser client through Shomei only once the actual callback has been validated. Use the exact option names reported by the Labs Pod and store the client secret without adding it to log output or plan text.

```bash
kubectl -n nagare-system exec deploy/shomei --   env LC_ALL=C.UTF-8 shomei-admin oauth-clients create     --display-name 'Hanmoto Labs Browser' --type confidential     --redirect-uri https://hanmoto.labs.topagentnetwork.net/auth/callback --scope openid
```

Package and apply reviews as described in the [deployment runbook](../user/deploy-on-nagare.md). The platform schema review, migration and image are recorded together in the release evidence. In mori://tan/tan-ng-labs, use its `web/` workspace and run `just check` and `just test` for the portal navigation change. Verify an ordinary portal user sees the link without opening any administrative page.

## Validation and Acceptance

M1 confirms that the target Shomei issuer supports authorization code and PKCE, the registered callback matches, the review uses the intended En tenant and schema, and the application catalog API can serve existing data after migration. Prove the native bearer publish and view journey still works. M2 proves one clean passkey flow and one existing Labs session, returns both people to the same current or pinned path, and verifies a different person's denial without metadata leaks. Use access-controlled test publications and confirm browser credentials remain on the viewer host.

M3 is accepted when a non-admin publisher follows **Publications**, creates a publication containing HTML and an asset, and revises it. A second ordinary person opens the resulting member link under their own access. A guest session opens an external link and a fresh guest visit fails after revocation. An ordinary member without creator authority can browse their permitted catalog and has no publish action. Check the direct viewer URL, content isolation and machine API alongside the browser workflows. Record which candidate served each proof.

## Idempotence and Recovery

Check registered clients before creating another. Use reviewed, uniquely named test publications and clean up only test data according to the Labs operator procedure. Maintain the previous app revision and database recovery point before applying migrations. On a failed rollout, disable the portal entry and browser sign-in if needed, and recover via a reviewed known-good application revision whose En and PostgreSQL compatibility has been verified. Reverse schema changes only after validating their effects on persisted tuples and current binaries.

## Interfaces and Dependencies

M1 can begin after M1 of [docs/plans/15-open-hanmoto-publication-links-with-labs-sign-in.md](15-open-hanmoto-publication-links-with-labs-sign-in.md) defines and proves the browser session and app configuration. M2 also needs that plan's accepted M2 viewer. M3 requires both [docs/plans/16-browse-and-publish-hanmoto-revisions-in-the-browser.md](16-browse-and-publish-hanmoto-revisions-in-the-browser.md) and [docs/plans/17-share-hanmoto-publications-from-the-browser.md](17-share-hanmoto-publications-from-the-browser.md) complete. This plan owns live configuration, the Labs portal handoff and dated acceptance. The Hanmoto API continues to own publication behavior.
