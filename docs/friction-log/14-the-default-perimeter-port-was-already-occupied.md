---
type: Friction Entry
title: "The default perimeter port was already occupied"
description: "An existing container forwarded port 8080 and the first perimeter Hurl run reached that service, returning HTTP 404."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-27T14:07:26Z"
frictionId: FRIC-14
status: "resolved"
impact: detour
kind: environment
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/hanmoto"
plan: "docs/plans/9-conform-the-management-api-to-the-fleet-http-standards.md"
workaround: "Both just recipes accept the same explicit port. Verified the fixture through port 18080."
resolution: "Both fixture recipes accept a port override so the existing listener and the disposable fixture can coexist."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-27T14:08:53Z"
    change: "Resolve the port collision with a documented port argument."
---
# The default perimeter port was already occupied

## Attempted

Start just api-perimeter-server and run just api-perimeter

## Encountered

Port 8080 was already owned by a container forwarding process, and the requests did not reach the fixture.

```text
lsof -nP -iTCP:8080 -sTCP:LISTEN identified container as the existing port owner.
```

## Workaround

Both just recipes accept the same explicit port. Verified the fixture through port 18080.
