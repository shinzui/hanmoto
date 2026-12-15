---
id: 30
slug: report-the-hanmoto-cli-version-and-build-revision
title: "Report the Hanmoto CLI version and build revision"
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
      at: 2026-12-15T12:25:53Z
      mode: "implement"
      note: "Implement and verify compile-time build identification"
---

# Report the Hanmoto CLI version and build revision

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A bug report should identify the exact CLI someone ran, even on a laptop without a configured server. The root version option prints the client package version and, when known, a short build revision. The same installed program gives the same answer from any directory.

## Progress

- [x] 2026-12-15. Cabal reported `hanmoto v0.1.0.0 (564a3a3)` with invalid configuration and from a different Git repository. The version and configuration suites passed.
- [x] 2026-12-15. The clean Nix build reported `hanmoto v0.1.0.0 (c34e89a)` and passed the exact-revision suite. The dirty build and all three pure rendering cases passed.

## Surprises & Discoveries

The Nix override passes the macro as one configure argument. `builtins.toJSON` quotes the short revision for CPP. The dirty build reported `hanmoto v0.1.0.0 (dirty)` and a GHCi assertion covered all three pure rendering cases.

## Decision Log

2026-12-15. Use the package's generated version and compile-time revision. Running Git at invocation would identify the user's publication repository instead of the executable.

## Outcomes & Retrospective

The root version option works before configuration in the Cabal and packaged executables. Cabal uses the revision from compilation. Nix embeds the source snapshot revision. Builds without either source of revision metadata omit the suffix.

## Context and Orientation

The executable named `hanmoto` belongs to `hanmoto-client/hanmoto-client.cabal`, currently version 0.1.0.0. In `hanmoto-client/app/Main.hs`, `main` builds parser information, runs `Options.execParserPure` and replaces unsuccessful parse errors with a generic exit 2 to avoid echoing sensitive arguments. Informational results already go through `Options.handleParseResult`. Today the version option takes the error branch. No command is required for configuration diagnostics.

[ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) ties credentials and bindings to a resolved deployment. Version reporting needs neither. Follow the [Jitsurei build revision recipe](mori://shinzui/haskell-jitsurei/docs/cli-version-git-sha). In this checkout `flake.module.nix` defines the application overlay for local packages, selects the client executable and wraps it on Linux. The default Nix output is the server, so select the CLI explicitly.

## Plan of Work

### Milestone 1. Identify the local build

Add `tests/acceptance/cli-version.py` taking an absolute executable path. Derive the expected numeric version from the top-level Cabal version field relative to the test file. Demonstrate the current exit 2 before adding the option. In `hanmoto-client/app/Version.hs` format `Paths_hanmoto_client.version` with `Data.Version.showVersion`. Register the generated module in both executable `autogen-modules` and `other-modules`, and list `Version` in the latter. Add the executable dependency on `githash`. Use its fallible `tGitInfoCwdTry` compile-time expression, taking the first seven hexadecimal characters of `giHash` when successful. Use the build definition from milestone 2 if Git is unavailable, then omit the entire suffix when neither source exists. Keep formatting pure and test these three inputs independently.

Attach an `Options.infoOption` with the long name `version` beside the root helper. Keep the sanitized failure branch intact and leave `Command`, server selection and publication execution alone. Add an invocation to the CLI section of `README.md`. A freshly built executable must print one line, exit successfully and never run configuration, even with a nonexistent explicit config file.

### Milestone 2. Identify the packaged build

Nix builds from a source snapshot without Git metadata. Access `inputs.self.shortRev or "dirty"` in `flake.module.nix` and extend only the `hanmoto-client` branch of the existing `applicationOverlays` mapping. Append a GHC option through the existing Haskell override machinery, preserving other configure flags. The preprocessor definition `GIT_HASH` must expand to a quoted Haskell string containing the first seven revision characters or the literal dirty marker. Guard that definition in `Version.hs` with CPP, the compiler's conditional text preprocessor. Verify the quote handling through the packaged executable. Keep the Linux PATH additions, separate executable output and other packages unchanged.

## Concrete Steps

Run from the repository root in the development shell. Use a fresh build directory for the revision comparison if the checkout moved since compilation.

```bash
cabal build exe:hanmoto
cli=$(cabal list-bin exe:hanmoto)
"$cli" --version
git rev-parse HEAD | cut -c1-7
python3 -B tests/acceptance/cli-version.py "$cli" --expect-revision "$(git rev-parse HEAD | cut -c1-7)"
python3 -B tests/acceptance/cli-config.py "$cli"
```

For example, with the current package version, an illustrative revision and a build lacking all revision metadata respectively, expect these individual outputs.

```text
hanmoto v0.1.0.0 (a1b2c3d)
hanmoto v0.1.0.0
```

Once new source files are tracked, run the packaged check from the same root. Repeat the comparison on a clean committed checkout so the dirty fallback cannot hide broken injection.

```bash
out=$(nix build .#hanmoto --no-link --print-out-paths --no-write-lock-file)
"$out/bin/hanmoto" --version
python3 -B tests/acceptance/cli-version.py "$out/bin/hanmoto"
if test -z "$(git status --porcelain)"; then
  python3 -B tests/acceptance/cli-version.py "$out/bin/hanmoto" --expect-revision "$(git rev-parse HEAD | cut -c1-7)"
fi
```

## Validation and Acceptance

The script must check exact stdout including one final newline, empty stderr, exit 0 and discoverability in root help. Run it with an isolated home, invalid configuration and a missing token file, then from a different temporary Git repository. The text must be identical. Check that an unknown option still exits 2 without echoing its value and that ordinary subcommand help still works. The existing configuration suite must pass. Use an explicit expected suffix argument to the script for clean checks, comparing against the first seven characters of HEAD. A dirty Nix source prints `(dirty)`. Exercise the no-metadata case through a small pure rendering test or an unpacked source build with neither Git nor the macro. Reject empty parentheses, Git diagnostics and runtime lookups. Record a local line, a clean packaged line and fallback evidence here.

## Idempotence and Recovery

Builds and isolated tests can be rerun. To exclude stale compiled metadata, use a new temporary directory with the same `--builddir` value for Cabal build and list-bin. If Nix misses a source file, check Git tracking. If the clean build omits the hash, check preprocessor quoting and that the override reached the application client before changing any shared build settings.

## Interfaces and Dependencies

There is no prerequisite child. Export `Version.appVersionWithGit` as text for root help parsing. Keep it independent of the dispatch changes in [the guides plan](31-embed-offline-guides-in-the-hanmoto-cli.md). Use the existing [parser library](mori://pcapriotti/optparse-applicative/packages/optparse-applicative). Before choosing new bounds, locate dependency code through Mori, verify Hackage releases and upstream tags, then check the solver against `cabal.project` and the Nix application scope. Preserve the current compiler and index unless a verified need is recorded.
