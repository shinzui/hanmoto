---
id: 31
slug: embed-offline-guides-in-the-hanmoto-cli
title: "Embed offline guides in the Hanmoto CLI"
kind: exec-plan
created_at: 2026-12-15T12:17:32Z
intention: "intention_01m9wt1x2genk9c1zxp8524kw7"
master_plan: "docs/masterplans/6-add-version-reporting-help-guides-and-agent-assist-to-the-hanmoto-cli.md"
provenance:
  created_by:
    model: "gpt-6.3-astra"
    harness: "codex-cli"
    at: 2026-12-15T12:17:32Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-15T12:29:05Z
      mode: "implement"
      note: "Ship and verify embedded offline help topics"
---

# Embed offline guides in the Hanmoto CLI

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A first-time publisher can read setup instructions before configuring Hanmoto. Bare help lists the guides, a topic prints examples from the installed binary and existing command flags still explain syntax. The output works in a narrow terminal and when piped into a file.

## Progress

- [x] 2026-12-15. The index and config guide work from an isolated directory with broken YAML. Root and nested usage, sanitized failures and diagnostic precedence passed.
- [x] 2026-12-15. Cabal and the packaged Nix executable passed the byte-for-byte, source distribution and pseudo-terminal checks for all five guides. Existing configuration tests passed.

## Surprises & Discoveries

## Decision Log

2026-12-15. Keep the index deterministic and noninteractive for this small catalog. Use a shared registry for index, lookup, usage and assistant discovery. Send unknown topics to stderr with exit 2, consistent with Hanmoto usage errors.

## Outcomes & Retrospective

The binary embeds five guides and uses one topic registry for lookup, index and usage. A diagnostic request always takes the existing configuration path. Guides use local dispatch and therefore also work before initial setup. The same registry is ready for assistant context.

## Context and Orientation

In `hanmoto-client/app/Main.hs`, `parser` combines `CliConfig.cliOptions` and an optional management `Command`. After parsing, `main` calls `configure` even before handling logout. Configuration can exit with diagnostics without a command. Everything that reaches `execute` already has an authenticated connection. Existing flag help exits during parsing and the word `help` currently fails with exit 2.

[ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) requires target selection before using credentials or repository bindings. Guides need neither. [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) binds retries to the actor and original request. [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) explains why the guest URL is sensitive and cannot simply be retrieved again. Use [publishing](../user/publish-and-revise.md) and [sharing](../user/share-a-publication.md) for examples, checked against today's parser. The [Mori help decision](mori://shinzui/mori/okf/adrs/concepts/ADR-35) highlights the risk of changing diagnostics by splitting parsers. Keep one root subcommand table.

## Plan of Work

### Milestone 1. Read a guide without a server

Start `tests/acceptance/cli-help.py` with a failing request for the config topic using an isolated home. In `hanmoto-client/app/Help.hs` follow [embedded help topics](mori://shinzui/haskell-jitsurei/docs/cli-help-topics). Define a single ordered list of unique lowercase names, short descriptions and embedded UTF-8 content. Add `hanmoto-client/help/config.md` first. Cover the personal YAML location, operator-provided profiles, global options before commands, configuration checks, personal browser login, logout and direct token-file use. Use placeholders and omit all real credentials.

In `hanmoto-client/hanmoto-client.cabal` list the module under the executable, declare `help/*.md` in package-level `extra-source-files` and add `file-embed`. Compile each file into the binary with `Data.FileEmbed` and package-relative paths as in `hanmoto-server/src/Hanmoto/Server/Viewer.hs`. Preserve source bytes including the final newline. Never open a topic from a user-supplied path.

In `Main.hs` wrap the existing commands in an `Invocation` type with `Management Command` and `Guides Help.HelpCommand`. Keep the optional invocation alongside `CliOptions`. Route diagnostics through the existing `CliConfig.isDiagnostic` and `configure` path first, so a diagnostic cannot run a requested action. Otherwise handle guides and return before configuration. Retain the existing missing-command error, management dispatch, sanitized parser failures and root information options. Register the new subcommand with its own helper. Verify that the index, topic and nested usage are available even with a missing explicit configuration file.

### Milestone 2. Ship complete readable guides

Add `publish.md`, `revisions.md`, `share.md` and `projects.md` under `hanmoto-client/help/`. Walk through a first file or directory publish, finding an existing publication with list filters, adoption and the per-deployment Git mapping. Show safe retries, revision history, drafts, expected current and promotion. Contrast member access with pinned and follow-current guest links, one-time URLs and revocation. Cover project and slug together, association and dissociation. Use uppercase headings, blank lines between paragraphs and two-space indentation for examples. Check examples against actual nested help. Point to the offline index in `README.md`.

Apply [terminal-aware width](mori://shinzui/haskell-jitsurei/docs/cli-help-width). Parse one optional positional topic and a positive width override together. Bare help and the list flag give the same index with one description per name and an invocation hint. Explicit width wins even when piped. With no override and a terminal on stdout, query `terminal-size` and cap detected widths at 140. If output is redirected or detection fails, preserve the embedded bytes. Wrap prose on word boundaries, retaining headings, blank lines, long unbreakable words and indented examples. Avoid escape sequences and stdin reads. Accept mixed-case topic names. For an unknown topic list valid choices without reflecting arbitrary input. Add a `cli-help-test` recipe in `justfile` that builds the CLI and runs the new script.

## Concrete Steps

Run from the repository root in the development shell. The first invocation should print an index beginning with HELP TOPICS. The next two config requests must show the same guide.

```bash
cabal build exe:hanmoto
cli=$(cabal list-bin exe:hanmoto)
"$cli" help
"$cli" help config
"$cli" help CONFIG
"$cli" help --list
"$cli" help publish --width 60
"$cli" help --help
"$cli" publish --help
just cli-help-test
python3 -B tests/acceptance/cli-config.py "$cli"
cabal sdist hanmoto-client --list-only | grep 'help/.*md'
```

With the new files tracked by Git, verify the installed package from the same root.

```bash
out=$(nix build .#hanmoto --no-link --print-out-paths --no-write-lock-file)
python3 -B tests/acceptance/cli-help.py "$out/bin/hanmoto"
```

## Validation and Acceptance

The script takes an absolute binary path and locates expected source documents relative to itself. Run children in a temporary directory outside the checkout, with isolated HOME and XDG settings, malformed YAML, a token sentinel and a timeout. Verify exit 0, no stderr and no writes for normal help. Compare all registered redirected topics byte for byte with their files. Require every source to appear once in the list and in topic usage. Also check root discovery, nested command help and a no-argument usage error. Unknown names, extra positionals and invalid widths must exit 2 with empty stdout. An explicit missing config with a check diagnostic and a guide request must still exit 3 without a guide.

Use a Python pseudo-terminal with controlled column counts to compare auto-wrapping at 60 and 200 with explicit 60 and 140 after normalizing terminal line endings. Include a long prose paragraph, an indented command and a wider explicit override. Confirm the source distribution list includes each file. The existing configuration tests must stay green.

## Idempotence and Recovery

Tests use temporary files, no deployment or real user state. If a guide edit does not rebuild, touch `hanmoto-client/app/Help.hs`, rebuild and compare bytes again. Check package-relative paths, source inclusion and Git tracking before changing the embedding approach.

## Interfaces and Dependencies

No other plan must finish first. Export the following from `Help`, keeping summaries in registry order.

```haskell
helpCommandParser :: Parser HelpCommand
handleHelpCommand :: HelpCommand -> IO ()
topicSummaries :: [(Text, Text)]
```

[The assist plan](32-launch-interactive-agent-assistance-from-the-hanmoto-cli.md) adds one local invocation and one guide after acceptance. Keep [version reporting](30-report-the-hanmoto-cli-version-and-build-revision.md) independent. Use the existing [parser](mori://pcapriotti/optparse-applicative/packages/optparse-applicative). Check Mori sources and verify package releases on Hackage and upstream tags before setting bounds for embedding and terminal size. Confirm both resolve with `cabal.project` and the Nix application scope.
