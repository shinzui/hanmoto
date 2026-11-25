---
id: 1
slug: seed-the-keiro-service-and-migrate-postgresql
title: "Seed the Keiro service and migrate PostgreSQL"
kind: exec-plan
created_at: 2026-11-24T19:07:19Z
intention: "intention_01m87f6xr0eeh8rhc8eehe3tzd"
master_plan: "docs/masterplans/1-bootstrap-the-hanmoto-publication-service.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-11-24T19:07:19Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-11-25T04:09:20Z
      mode: "implement"
      note: "Generate the six-package seed and verify the composed PostgreSQL migrations and health routes"
---

# Seed the Keiro service and migrate PostgreSQL

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A developer can clone Hanmoto, enter a reproducible shell, start PostgreSQL, migrate an empty database and exercise a health route over HTTP. This provides the development environment for the [initial specification](../initial-spec.md).

## Progress

- [x] 2026-11-25. M1. The six packages build under GHC 9.12.4. The tests, OpenAPI freshness check, OKF version check and Mori validation passed. The process-compose database answered over its project socket on PostgreSQL 18.6.
- [x] 2026-11-25. M2. The migration executable applied 49 migrations on each of two fresh databases. A second apply reported every migration already applied and verification reported zero pending and unknown migrations. The server rejected the unmigrated database and both HTTP probes returned 200 after migration. The test-support fixture passed the same compatibility check.

## Surprises & Discoveries

The seed preview reported `.gitignore` as modified, but the Git object hash matched before and after reapplication. See FRIC-1 in docs/friction-log/.

## Decision Log

- 2026-11-25. Use the Hackage selection of retained runtime generation 6 from mori://shinzui/haskell-nix with index-state `2026-10-27T18:24:47Z`. Its releases include Keiro 0.22.0.0, Kiroku Store 0.12.0.0, Kiroku Store Migrations 0.7.2.0, pg-migrate 1.2.0.0 and Settei 0.3.0.0. Cabal and the Nix scope use the same first-party baseline.
- 2026-11-25. Keep a separate binary output for each executable. The application module disables the ephemeral fixture sublibrary in the production Nix recipe. Use one embedded migration plan for the CLI, server and database test support. See [the migration ADR](../adr/001-compose-one-postgresql-migration-plan.md).

## Outcomes & Retrospective

The six-package service baseline is ready for publication work. `nix build .#hanmoto-server .#hanmoto-migrate --no-link` passed on aarch64-darwin and the Cabal binaries passed the local database and HTTP checks. See the [README](../../README.md#local-development) for the startup sequence.

FRIC-1 was accepted with a byte-for-byte drift check. FRIC-2 was accepted after the regular Nix executable outputs built successfully.
## Context and Orientation

Hanmoto has a charter, specification, mori.dhall and an existing .seihou ledger for planning skills. It has no Cabal project or database. Use mori://shinzui/seihou-modules/seihou/modules/haskell-keiro-project, which composes mori://shinzui/seihou-modules/seihou/modules/nix-haskell-flake. The companion blueprint mori://shinzui/seihou-modules/seihou/blueprints/haskell-keiro-service explains how to implement the generated seed. Read the generated docs/bootstrap-keiro.md.

Use mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-4 for the six application packages and mori://shinzui/haskell-jitsurei/docs/core-standards for their GHC2024 common stanza and explicit deriving strategies. Use mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-1 for schema ownership and mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-5 for configuration. Hanmoto has no local ADR at creation.

## Plan of Work

M1. Configure the Keiro project module at the repository root. Persist project.name=hanmoto, project.namespace=Hanmoto, its synopsis and nix.okf=True in .seihou/config.dhall using the existing flat, escaped Dhall keys. The module enables nix.postgresql, nix.process-compose and the multi-package tools import. Check the effective settings in the generated files. Merge the six package entries and OpenAPI artifact into the existing mori.dhall, preserving its identity and document inventory. Keep project Nix wiring in flake.module.nix. Locate source with Mori and check the retained runtime against released upstream tags and Hackage before choosing bounds or a Cabal index-state. Match Cabal and Nix selections.

M2. In hanmoto-migrations compose pg-migrate components for the Kiroku store, Keiro framework and hanmoto application schema. Use the runtime packages’ migrations and qualified application SQL. For required PostgreSQL extensions select the module’s nix.pg-package and nix.pg-extensions for the same server major and test on a clean cluster. Provide a migrate CLI and public test-support sublibrary for ephemeral migrated databases. Wire hanmoto-server, bounded liveness and database compatibility/readiness into the seed’s injected probes. Use Settei settings for connections, config provenance and redaction. Every database-using worker must verify migration compatibility on startup.

## Concrete Steps

From the repository root persist the config, preview, then apply the same arguments.

```bash
seihou vars haskell-keiro-project
seihou vars nix-haskell-flake
seihou run haskell-keiro-project --dry-run --var mori.generate=false --var nix.okf=true
seihou run haskell-keiro-project --var mori.generate=false --var nix.okf=true
nix develop
okf --version
just build
just test
just openapi
just openapi-check
process-compose --no-server -f process-compose.yaml up
```

In a second development shell target the project-local database. Implement the migration and server entry points below.

```bash
pg_isready
psql -XAtc "select current_database()"
export DATABASE_URL="$PG_CONNECTION_STRING"
cabal run hanmoto-migrate -- up
cabal run hanmoto-migrate -- verify
cabal run hanmoto-server
```

From a third shell exercise the health routes and validate the inventory.

```bash
just api-test http://127.0.0.1:8080
mori validate
```

## Validation and Acceptance

Repeat the module preview with saved settings. Expect no drift, both existing spec docs discoverable, all six Cabal packages building and okf available from a fresh shell. Apply the migration twice on a scratch database and once on a fresh one. A compatible schema passes readiness. An unmigrated database produces an explicit startup or readiness failure. The seed fixture marker alone cannot establish migration success.

## Idempotence and Recovery

Review the module diff before applying. Preserve the charter, local configuration and ledger. Use migration status and verification to diagnose failed steps against an owned test database. Stop the project instance with process-compose. Keep generated tooling separate from authored migrations so module updates preserve them.

## Interfaces and Dependencies

No prerequisite. Outputs are cabal.project, domain/hanmoto.keiro-workspace, hanmoto-{core,api,server,workers,migrations,client}, the health/OpenAPI recipes and the migrated test database harness. Keep migration test support out of production dependency closures. Consult mori://shinzui/keiro-runtime-patterns/docs/migrations-service-package and mori://shinzui/keiro-runtime-patterns/docs/architecture-service-packages.
