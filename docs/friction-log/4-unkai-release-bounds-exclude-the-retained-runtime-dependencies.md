---
type: Friction Entry
title: "Unkai release bounds exclude the retained runtime dependencies"
description: "The released SDK initially failed in Cabal and the retained Keiro Nix scope because five declared dependency ranges exclude the versions already shared by the application."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-11-25T05:09:51Z"
frictionId: FRIC-4
status: logged
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/unkai"
affectedVersion: "0.1.0.1"
plan: "docs/plans/3-publish-verified-revisions-with-local-storage-and-unkai.md"
workaround: "Relax only the five SDK bounds in the Cabal project and scoped Nix application registry. Build the fixed Hackage sources with the retained runtime packages and exercise actual SDK storage and IAM HTTP requests."
tags:
  - "haskell"
  - "nix"
---
# Unkai release bounds exclude the retained runtime dependencies

## Attempted

Build the published 0.1.0.1 SDK through nix develop and cabal build hanmoto-core:lib:publication-storage.

## Encountered

Nix configure rejected the retained base64, http-api-data, crypton, crypton-x509 and crypton-x509-store versions. Cabal could not reconcile Unkai with the TLS dependency already using the retained X.509 packages.

```text
Cabal-8010 reported incompatible base64 and http-api-data for unkai-core. Cabal-7107 reported unkai crypton-x509 ^>=1.7 conflicting with the installed TLS dependency on 1.9.1.
```

## Workaround

Relax only the five SDK bounds in the Cabal project and scoped Nix application registry. Build the fixed Hackage sources with the retained runtime packages and exercise actual SDK storage and IAM HTTP requests.
