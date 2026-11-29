---
type: Friction Entry
title: "Disposable HTTPS fixture needs a DNS certificate name"
description: "The gateway HTTP client's name validation rejected a fixture certificate with only an IP subject alternative name, delaying the first Kansoku round trip."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-29T21:20:35Z"
frictionId: FRIC-23
status: "accepted"
impact: detour
kind: environment
origin: "mori://shinzui/hanmoto"
affects: "https://hackage.haskell.org/package/crypton-x509-validation-1.9.1"
plan: "docs/plans/20-export-artifact-views-to-kansoku-from-an-opt-in-gateway.md"
workaround: "Use an HTTPS localhost origin, a DNS:localhost certificate SAN, and process-local CA trust."
resolution: "Use a DNS subject alternative name and process-local trust for the disposable collector endpoint."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-11-29T21:23:17Z"
    change: "Accepted the local fixture setup after successful HTTPS delivery and query."
---
# Disposable HTTPS fixture needs a DNS certificate name

## Attempted

Send a gateway page view to a disposable Kansoku over HTTPS at 127.0.0.1 with the fixture CA in SSL_CERT_FILE.

## Encountered

The same Haskell TLS client reproduced a NameMismatch while the fixture was reachable via curl.

```text
HandshakeFailed (Error_Protocol "certificate rejected: [NameMismatch \"127.0.0.1\"]" CertificateUnknown)
```

## Workaround

Use an HTTPS localhost origin, a DNS:localhost certificate SAN, and process-local CA trust.
