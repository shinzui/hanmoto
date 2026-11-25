---
type: Capability
title: "Serve isolated publication revisions"
description: "Serve a concrete authorized revision on a separate origin using a short-lived signed grant and a read-only gateway."
capabilityId: CAP-3
tags: ["gateway", "viewer", "isolation"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
provider: mori://shinzui/hanmoto
status: shipped
stability: experimental
since: unreleased
packages:
  - hanmoto-api
  - hanmoto-core
  - hanmoto-server
interface:
  - "hanmoto-gateway"
  - "/v1/publications/{publication}/revisions/{revision}/view-grant"
evidence:
  - kind: test
    resource: hanmoto-server/test/GatewayTest.hs
    proves: "Exercises host and revision binding, expiry, verification-key overlap, invalid paths, and bounded manifest freshness."
  - kind: test
    resource: hanmoto-server/test/browser-isolation.mjs
    proves: "Exercises sandboxed and full-screen content, relative assets, viewer reauthorization, and the selection bridge in Chromium."
---

# Serve isolated publication revisions

A member viewer requests a grant for one authorized revision. The isolated gateway verifies the signature, expiry, content origin, and requested path. It reads only manifest-declared files and can run with read-only storage access. The viewer uses an opaque iframe and reauthorizes through the management API when requesting a fresh grant.

This capability covers Hanmoto's viewer and gateway. The deployment supplies wildcard TLS, host-preserving routing, and key distribution. [Isolation decision](../adr/006-bind-view-grants-to-isolated-origins.md) · [Operator runbook](../user/operate-standalone.md)

## Evidence

- Exercises host and revision binding, expiry, verification-key overlap, invalid paths, and bounded manifest freshness. [GatewayTest.hs](../../hanmoto-server/test/GatewayTest.hs)
- Exercises sandboxed and full-screen content, relative assets, viewer reauthorization, and the selection bridge in Chromium. [browser-isolation.mjs](../../hanmoto-server/test/browser-isolation.mjs)
