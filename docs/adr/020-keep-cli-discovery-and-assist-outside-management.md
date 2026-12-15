# ADR 020. Keep CLI discovery and assist outside management

Status accepted, 2026-12-15.

## Context

A new publisher needs help before selecting a deployment or signing in. Hanmoto
also needs a way to show what an interactive provider will receive before the user
starts a session. [ADR 019](019-bind-cli-state-to-the-selected-deployment.md)
binds credentials and publication state to a selected deployment.

## Decision

Keep one root argument parser and give configuration diagnostics priority over
actions. Version and guides return before configuration. Embed the guides in the
CLI and use their registry for topic lookup, the help index and assistant context.
Management commands continue to resolve their target before authentication.

Assist resolves the same configuration layers, with its named flags given
highest priority. It uses a setup status and two Git facts in the system context.
The setup status describes selection and profile matching. The Git facts are worktree
discovery and presence of the publication mapping file. Construct the context from
fixed prose and the guide registry. Keep the user's question in its own field.
The preview prints the context locally.

Use Baikai to launch the selected provider in the caller's directory. Remove
Hanmoto environment variables from the child environment and retain the
provider's normal environment. Claude Code uses its normal permission prompts
with an empty Hanmoto tool allow-list. Codex starts in the read-only sandbox with
on-request approvals. Provider rendering and spawn failures end the invocation.
After a successful start, use the provider's exit code.
[Baikai interactive launches](mori://shinzui/baikai/docs/interactive-launches)

## Consequences

Discovery works offline. Starting an interactive session gives the provider the
previewed context and optional question, along with its usual access to local
files under the selected permissions. Hanmoto's management service continues to
enforce publication authority. [ADR 005](005-gate-management-on-publication-authority.md)
