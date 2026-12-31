---
okf_version: "0.2"
---

# Files

- [profile.dhall](profile.dhall)

# Capability

- [Administer publications](administer-publications.md) - List and administer publications across the deployment through the inherited En policy.
- [Authorize standalone publication management](authorize-standalone-management.md) - Authenticate direct Shomei sessions and enforce publication decisions and relationship writes through En.
- [Manage deployment membership](manage-deployment-membership.md) - Enroll people in a deployment and check how they hold access, from the CLI or the management API.
- [Manage publications from an interface](manage-publications-from-an-interface.md) - Discover the caller's capabilities and manage visible publications from an allowed browser origin.
- [Publish versioned HTML](publish-versioned-html.md) - Publish verified HTML bundles as immutable revisions and control which revision readers see as current.
- [Validate and resolve publication passages](resolve-discussion-passages.md) - Serve authorized canonical revision text and validate or relocate a recorded passage using a trusted publication association.
- [Serve revision thumbnails](revision-thumbnails.md) - Render and serve an authorized WebP preview of a revision's entry page.
- [Serve isolated publication revisions](serve-isolated-revisions.md) - Serve a concrete authorized revision on a separate origin using a short-lived signed grant and a read-only gateway.
- [Share revisions with guests](share-revisions-with-guests.md) - Issue expiring pinned or follow-current links that guests can redeem and authorized managers can revoke.
- [Share roles through collections](share-roles-through-collections.md) - Group publications under shared roles while preserving individual ownership and direct access.
