---
id: 32
slug: launch-interactive-agent-assistance-from-the-hanmoto-cli
title: "Launch interactive agent assistance from the Hanmoto CLI"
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
      at: 2026-12-15T12:32:29Z
      mode: "implement"
      note: "Implement preview and both interactive provider launches"
---

# Launch interactive agent assistance from the Hanmoto CLI

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

A publisher can ask an interactive coding assistant how to configure Hanmoto, find a publication or prepare a safe revision. They can inspect the exact Hanmoto context first, without an assistant installed. Launching a session requires a local Claude Code or Codex executable. It requires no Hanmoto account.

## Progress

- [x] 2026-12-15. The packaged preview matched the real help index and passed checks inside and outside a temporary Git worktree, with no provider installed.
- [x] 2026-12-15. Cabal and the packaged CLI passed provider argument, environment, diagnostics, state, configuration precedence and exit-code checks using fakes. The incompatible-safety check refused before spawn and used the sanitized exit 1 path.

## Surprises & Discoveries

The pinned Nix application scope selects Baikai 0.8.0.0 with the 0.7.1.1 Claude and OpenAI launchers. Verified releases and tags for that cohort support both launch policies and share an effort vocabulary of minimal through max. Cabal and Nix use the same released API. Cabal needed the same two SDK upper-bound exceptions already applied in the Nix runtime for `http-api-data` and `http-client-tls`. Baikai removes surrounding whitespace from the system context. Hanmoto passes the context body unchanged and adds the stdout line terminator only for the preview. [FRIC-26](../friction-log/26-the-retained-nix-application-scope-uses-an-older-baikai-release.md)

## Decision Log

2026-12-15. Start with Claude Code as the documented default and offer Codex explicitly. Keep the user question separate from trusted guidance. Limit repository discovery to worktree and mapping-file presence so a repository cannot inject publication content or instructions into the system prompt. Hanmoto has no installed skill kit to attach.

2026-12-15. Apply named assist flags as the final Settei layer for both assist and root diagnostics. Diagnostics still enforce management target selection and exit before any provider launch.

## Outcomes & Retrospective

The preview and both provider launches use the same context body. Tests compare it against the help index and observe both providers with isolated homes. Both providers received the caller's working directory and preserved the question as one positional argument. See [ADR 020](../adr/020-keep-cli-discovery-and-assist-outside-management.md) for the dispatch, data and permission boundaries.

Accepted [FRIC-26](../friction-log/26-the-retained-nix-application-scope-uses-an-older-baikai-release.md) after verifying the retained cohort in Cabal and Nix.

## Context and Orientation

Begin only after [the offline guides plan](31-embed-offline-guides-in-the-hanmoto-cli.md) is Complete. It provides the local `Invocation` branch in `hanmoto-client/app/Main.hs` and `Help.topicSummaries` in `hanmoto-client/app/Help.hs`. The pre-initiative executable rejects agent commands with exit 2. Existing `CliConfig.configure` in `hanmoto-client/app/CliConfig.hs` resolves settings, enforces a target and returns credentials. Calling that whole function for assist would make initial setup help depend on an already working deployment.

[ADR 019](../adr/019-bind-cli-state-to-the-selected-deployment.md) protects deployment-specific credentials and bindings. [ADR 005](../adr/005-gate-management-on-publication-authority.md) requires fresh authority for management actions. [ADR 003](../adr/003-commit-revision-facts-and-receipts-together.md) constrains retries to their original intent. [ADR 007](../adr/007-record-share-lifecycle-and-bound-redemption.md) makes a guest URL a secret. An assistant session confers no publication rights. Never fetch personal session data, read binding contents or suggest pasting bearer links into a chat.

Use the [Jitsurei assist pattern](mori://shinzui/haskell-jitsurei/docs/cli-agent-assist-commands), [per-command settings](mori://shinzui/haskell-jitsurei/docs/cli-per-command-agent-config) and [interactive launcher guide](mori://shinzui/baikai/docs/interactive-launches). The [kit pattern](mori://shinzui/haskell-jitsurei/docs/cli-skill-and-agent-registry) applies to distributed skills. Leave extra directories and provider arguments empty here.

## Plan of Work

### Milestone 1. Inspect the same context the session will use

Add `hanmoto-client/app/AgentAssist.hs` to the executable and register nested agent and assist parsers with help at both levels. Support the debug switch, provider, model, effort and one optional quoted question. Keep the root diagnostic path first. Return from local dispatch before the management client, credential store, browser, HTTP manager or publish lock can run. A missing subcommand or malformed argument follows the sanitized exit 2 path.

Use the [Settei standard](mori://shinzui/keiro-runtime-patterns/docs/config-settei-cli-standard) within the existing YAML loader. Factor the source collection from `CliConfig.configure` so assist can read the same settings without requiring the selected-target invariant or constructing credentials. Retain that invariant for management and normal diagnostics. Declare optional `agent.assist.provider`, `agent.assist.model` and `agent.assist.effort` in `settings`, the public report and schema. Bind `HANMOTO_AGENT_ASSIST_PROVIDER`, `HANMOTO_AGENT_ASSIST_MODEL` and `HANMOTO_AGENT_ASSIST_EFFORT` explicitly. Use the existing order of built-ins, personal file, explicit files, environment and command-line overrides. Named assist flags come after root overrides. Preserve source information for diagnostics. Do not introduce a workspace configuration loader.

Accept `claude` and `codex`. Default to Claude and leave model and effort unset unless requested. Parse effort with `Baikai.ThinkingLevel.parseThinkingLevel`, reject unsupported values, and reject blank, option-like or control-containing model identifiers. Keep invalid values out of diagnostics. Preserve exit 3 for file errors and 4 for invalid resolved settings. A missing personal file is fine. If a server alias was selected, describe only whether it matches a configured profile. Do not include its literal name or endpoint. The absence of a target is useful setup context.

Gather a small record of facts. Reuse the Git discovery in `hanmoto-client/app/Repository.hs` from the current directory, extracting root discovery if needed. Check only whether `hanmoto.publications.json` exists at the root. Treat missing Git or a non-worktree as unavailable. Never use `withRepository`, `readBindings` or `readPending`. Supply the actual working directory through the launch request. Use fixed descriptions in the prompt to avoid exposing absolute paths.

Write a pure renderer producing Markdown headed “Hanmoto publishing assistant” with local setup status, worktree facts, workflow advice and the actual topic names, descriptions and help invocations from `Help.topicSummaries`. Explain how to verify a target, find a publication, check current before changing it, retry an interrupted operation and distinguish member links from guest secrets. Tell the assistant to confirm the target and user intent before mutations. Use [the publishing guide](../user/publish-and-revise.md) for syntax. Keep the question separate. Debug writes only this system context to stdout with one final newline and exits 0. Compare it against the running help index before adding provider launches.

### Milestone 2. Launch the requested provider

Expose this command shape in nested help. The question is one positional argument.

```text
hanmoto agent assist [--debug] [--provider claude|codex] [--model MODEL] [--effort LEVEL] [QUESTION]
```

Construct one `Baikai.Interactive.interactiveLaunchRequest` with the user's question or a short default asking what the publisher wants to do. Set `systemPrompt` to the previewed text, `workingDir` to the caller's directory, and attach model and effort. Pass arguments through Baikai without a shell. Use `ClaudeAllowedTools []` for no extra pre-approved Claude tools. This relies on Claude's normal permission prompts and offers no read-only guarantee. Use `CodexSandbox CodexReadOnly CodexApprovalOnRequest` for Codex. Explain these differences and provider access to local files in the guide.

Use `Baikai.Provider.Claude.Interactive.launchClaudeInteractive` and `Baikai.Provider.OpenAI.Interactive.launchCodexInteractive` with their default configs. The former renders a system prompt option. The latter prefixes context to the user prompt. Let the library handle the positional separator. The launchers inherit the environment. Before launch in this single-command process remove Hanmoto environment variables, including token and token-file settings, while preserving PATH, HOME, terminal and provider configuration. Never pass raw options, environment snapshots or exception payloads to the prompt or error stream.

Return a sanitized error and exit 1 on a rendering refusal or spawn failure. Mention the missing executable when appropriate. Never retry with weaker permissions or a different provider. Propagate the child's exit code unchanged after a successful launch. Add `hanmoto-client/help/agent.md` to the topic registry, update `README.md` and add a `cli-assist-test` recipe in `justfile`. Document the preview, settings, optional question and that normal execution sends context to the chosen provider. Record the adopted data and permissions boundary in `docs/adr/`.

## Concrete Steps

Run from the repository root in the development shell. Use a temporary home for the preview. These invocations require no vendor account.

```bash
cabal build exe:hanmoto
cli=$(cabal list-bin exe:hanmoto)
"$cli" agent --help
"$cli" agent assist --help
home_dir=$(mktemp -d)
HOME="$home_dir" XDG_CONFIG_HOME="$home_dir" "$cli" agent assist --debug
HOME="$home_dir" XDG_CONFIG_HOME="$home_dir" "$cli" agent assist --provider codex --debug
"$cli" help agent
just cli-assist-test
python3 -B tests/acceptance/cli-help.py "$cli"
python3 -B tests/acceptance/cli-config.py "$cli"
```

With sources tracked, check the packaged binary from the same root.

```bash
out=$(nix build .#hanmoto --no-link --print-out-paths --no-write-lock-file)
python3 -B tests/acceptance/cli-assist.py "$out/bin/hanmoto"
```

## Validation and Acceptance

Create `tests/acceptance/cli-assist.py` taking one absolute executable path. Use temporary homes, controlled PATH, timeouts, no live credentials and fake executables named `claude` and `codex` that write received arguments, working directory and selected environment presence checks to a fixture file. Ensure tests cannot fall through to installed providers. Compare debug output inside and outside a temporary Git repo, before and after creating a mapping file. Confirm topic parity including the new agent guide. A missing config, no default server and no provider must still permit a preview. A broken explicit file must fail safely. Use sentinel values in environment, token file, mapping, pending state and configuration. Verify no sentinel reaches output or provider arguments, no Hanmoto environment survives launch and no state is created or changed. Debug and diagnostics must never invoke the fakes.

Test default and explicit provider selection, YAML, environment, root overrides, named options, invalid values and precedence. Require Claude's system prompt to match the preview and Codex's positional prompt to contain the same context before the question. Verify the separator, model, translated effort and Codex policy, with no extra permissions. A question containing spaces, shell punctuation or a leading dash after the separator must remain data. Have each fake exit 0 and 17 and verify exact propagation. Test a missing executable and a refused request with no retry. Exercise a deliberately incompatible safety request through a small Haskell test of the Baikai command builder and Hanmoto's refusal handler if normal options cannot construct it. No paid session is needed.

The refusal check uses the released Claude command builder with a Codex-only policy, then passes the launcher's refusal through Hanmoto's handler. Run this in `cabal repl exe:hanmoto` and expect the fixed safety-policy error and `Left (ExitFailure 1)`.

```haskell
:module *AgentAssist
import System.Exit (ExitCode)
let incompatible = (Interactive.interactiveLaunchRequest "fixture") {Interactive.safety = Interactive.CodexSandbox Interactive.CodexReadOnly Interactive.CodexApprovalOnRequest}
let cfg = Claude.defaultClaudeInteractiveConfig
case Claude.claudeInteractiveCommand cfg incompatible of { Left _ -> try @ExitCode (Claude.launchClaudeInteractive cfg incompatible >>= finishLaunch "claude" . Right) >>= print; Right _ -> putStrLn "Unexpectedly accepted incompatible safety request" }
```

## Idempotence and Recovery

Tests should create and discard their own directories, including Git fixtures. If argument checks fail, inspect the fake's recorded argument array and compare with the selected library's pure command builder. Fix the request or dependency selection. Never fall back to a raw shell command or weaken safety. Keep management configuration tests passing throughout.

## Interfaces and Dependencies

The only hard dependency is the completed [guides plan](31-embed-offline-guides-in-the-hanmoto-cli.md). Keep the context renderer independent of IO and consume the live list of name and description pairs. Add [Baikai core](mori://shinzui/baikai/packages/baikai), [Claude](mori://shinzui/baikai/packages/baikai-claude) and [OpenAI](mori://shinzui/baikai/packages/baikai-openai) to the executable in `hanmoto-client/hanmoto-client.cabal`, retaining the threaded runtime. Inspect Mori sources, Hackage and upstream tags before selecting compatible released bounds. Verify both provider builders and refusal types against the selected releases. Check `cabal.project` with its retained index and `flake.module.nix` with its existing `shikumi-baikai` selection before adjusting either. Keep changes scoped to the CLI and verify both build paths.
