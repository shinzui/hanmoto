# Compose one PostgreSQL migration plan

## Status

Accepted.

## Context

The publication service stores its event history, Keiro framework state, and
application projections in one PostgreSQL database. These areas have different
schema owners and release cadences. Deployment, service startup, and database
tests need to agree on the expected migration history.

## Decision

Compose the released Kiroku and Keiro components with Hanmoto's embedded
application migrations, in that dependency order. Store application tables in
the dedicated `hanmoto` schema and qualify references in application SQL. The
one `hanmoto-migrate` job applies the plan. The server checks compatibility
before serving and uses the same plan for readiness. Database-backed workers
must run the same startup check before claiming work.

The local Cabal project and Nix use the Hackage selection of generation 6 from
`mori://shinzui/haskell-nix`. The migrations package exports a test-support
sublibrary that starts an isolated PostgreSQL fixture with all three components.

## Consequences

Add application changes as forward migrations, and include them in the embedded
manifest. Keep database credentials in the secret Settei setting `database.url`.
Use the same plan in rollout jobs and probes so a replica can detect an
incomplete or incompatible migration ledger.

See mori://shinzui/keiro-runtime-patterns/okf/adrs/concepts/ADR-1 and
mori://shinzui/keiro-runtime-patterns/docs/migrations-service-package.
