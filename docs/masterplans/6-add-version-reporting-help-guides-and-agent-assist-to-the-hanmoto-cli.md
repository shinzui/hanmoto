---
id: 6
slug: add-version-reporting-help-guides-and-agent-assist-to-the-hanmoto-cli
title: "Add version reporting, help guides and agent assist to the Hanmoto CLI"
kind: master-plan
created_at: 2026-12-15T12:16:48Z
intention: "intention_01m9wt1x2genk9c1zxp8524kw7"
provenance:
  created_by:
    model: "gpt-6.3-astra"
    harness: "codex-cli"
    at: 2026-12-15T12:16:48Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-15T12:25:53Z
      mode: "implement"
      note: "Coordinate and verify all three CLI changes"
---

# Add version reporting, help guides and agent assist to the Hanmoto CLI

This MasterPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.


## Vision & Scope

A person with just the installed binary can identify the build, learn how to publish and inspect what an assistant would receive before opening an interactive session. All four examples work without a Hanmoto account or deployment.

```bash
hanmoto --version
hanmoto help
hanmoto help publish
hanmoto agent assist --debug
```

Without the debug flag, assist starts Claude Code or Codex in the caller's directory. Hanmoto supplies guidance and local context. It performs no publication, login or remote discovery on the user's behalf. Preserve ordinary flag help, configuration diagnostics, authentication, JSON responses and exit behavior for existing commands. Server changes, kit distribution, unattended agents and a fuzzy topic picker are outside this initiative.

## Decomposition Strategy

The [version pattern](mori://shinzui/haskell-jitsurei/docs/cli-version-git-sha) is a build and parser feature. The [guide](mori://shinzui/haskell-jitsurei/docs/cli-help-topics) and [width](mori://shinzui/haskell-jitsurei/docs/cli-help-width) patterns produce an offline reference. The [assist pattern](mori://shinzui/haskell-jitsurei/docs/cli-agent-assist-commands) consumes that reference and adds an external process whose arguments and exit behavior need their own tests. Giving dispatch to the first local subcommand keeps every child independently observable.

[ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) reserves credentials and publication bindings for a selected deployment. Keep local commands outside that path. [ADR 005](../adr/005-gate-management-on-publication-authority.md) leaves authorization with the service. [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) explains safe retries and [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) distinguishes guest secrets from member links. Both constrain the advice in guides and prompts. The [Mori help decision](mori://shinzui/mori/okf/adrs/concepts/ADR-35) concerns its own grouped parser. Hanmoto needs to preserve its existing argument grammar while adding discovery.

## Exec-Plan Registry

| # | Title | Path | Hard Deps | Soft Deps | Status |
|---|-------|------|-----------|-----------|--------|
| 30 | Report the Hanmoto CLI version and build revision | [docs/plans/30-report-the-hanmoto-cli-version-and-build-revision.md](../plans/30-report-the-hanmoto-cli-version-and-build-revision.md) | None | None | Complete |
| 31 | Embed offline guides in the Hanmoto CLI | [docs/plans/31-embed-offline-guides-in-the-hanmoto-cli.md](../plans/31-embed-offline-guides-in-the-hanmoto-cli.md) | None | None | Complete |
| 32 | Launch interactive agent assistance from the Hanmoto CLI | [docs/plans/32-launch-interactive-agent-assistance-from-the-hanmoto-cli.md](../plans/32-launch-interactive-agent-assistance-from-the-hanmoto-cli.md) | EP-31 | None | Complete |

## Dependency Graph

Version reporting and embedded guides may proceed independently. Assist requires the completed guides because its prompt lists the shipped topics and uses their local command dispatch. In a single session follow registry order. Version reporting integrates with both through the root parser and packaged binary.

## Integration Points

The guides child owns the invocation type, subcommand registration and split before configuration in `hanmoto-client/app/Main.hs`. The version child owns the root information option beside the existing helper. Assist adds a local case, consumes topic names and descriptions from `hanmoto-client/app/Help.hs` and contributes its own guide through that registry. Its first check compares the debug prompt with the real index before wiring providers.

The version child owns the build stamp and application overlay in `flake.module.nix`. Preserve the Linux wrapper. Each child owns its executable dependencies and modules in `hanmoto-client/hanmoto-client.cabal` and any required solver adjustments in `cabal.project`. The guides child owns embedded source declarations, the CLI discovery paragraph in `README.md` and the offline test entry in `justfile`. Version supplies its own test and README line independently. Assist extends discovery and tests with provider-specific cases. Keep the shared files additive and run the combined checks below after merging. As status changes, the coordinator mirrors the registry in `mori/agent-plans.dhall`.

From the repository root in the development shell, the coordinator checks the same packaged executable with all three suites and reruns existing publication tests. Include new build inputs in the Git source visible to Nix. The offline suites must use temporary homes and fake providers only.

```bash
set -e
just cli-publish-test
out=$(nix build .#hanmoto --no-link --print-out-paths --no-write-lock-file)
for suite in cli-version cli-help cli-assist; do
  python3 -B "tests/acceptance/$suite.py" "$out/bin/hanmoto" || exit 1
done
```

All checks must pass, including version on a clean revision, guides from outside the checkout and matching debug and provider context. The local dispatch and provider data boundary are recorded in [ADR 020](../adr/020-keep-cli-discovery-and-assist-outside-management.md). Review the three decision logs for further durable changes at closeout.

## Progress

All three children are complete. The combined packaged acceptance and publication regression checks passed on 2026-12-15.

## Surprises & Discoveries

## Decision Log

2026-12-15. Share a single topic registry between the CLI and the assistant so guidance stays discoverable when topics change. This makes guides a prerequisite for assist. The version option can ship on its own.

## Outcomes & Retrospective

The installed CLI reports its build version and embeds six offline guides. The interactive publishing assistant previews its context before launch and provides that same context to the chosen provider. One shared guide registry drives the index, topic usage and assistant context. [ADR 020](../adr/020-keep-cli-discovery-and-assist-outside-management.md)

The version, guide and assist suites passed against Cabal and the same packaged CLI. The clean build reported its Git revision, the source-only rendering omitted the suffix and both fake providers preserved their exit codes. The existing CLI configuration and PostgreSQL-backed management and publication tests passed through `just cli-publish-test`.
