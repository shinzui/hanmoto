---
id: 25
slug: configure-named-hanmoto-servers-with-settei
title: "Configure named Hanmoto servers with Settei"
kind: exec-plan
created_at: 2026-12-04T21:15:18Z
intention: "intention_01m91e15p6ezz905efvxesshe7"
master_plan: "docs/masterplans/5-publish-to-multiple-hanmoto-servers-with-personal-sign-in.md"
provenance:
  created_by:
    model: "gpt-6.2-astra"
    harness: "codex-cli"
    at: 2026-12-04T21:15:18Z
  revisions:
    - model: "gpt-6.2-sol"
      harness: "codex-cli"
      at: 2026-12-04T21:40:22Z
      mode: "implement"
      note: "Implement named YAML profiles, validated diagnostics and two-listener routing acceptance"
---

# Configure named Hanmoto servers with Settei

This ExecPlan is a living document. The sections Progress, Surprises & Discoveries,
Decision Log, and Outcomes & Retrospective must be kept up to date as work proceeds.
If durable project context changes, update or create ADRs in docs/adr/ in the same change.
Record friction met while implementing in the friction-log bundle as it occurs (see FRICTION.md).


## Purpose / Big Picture

An engineer keeps two named servers in a personal configuration file, chooses a default, and can override it for one command with `hanmoto --server staging publish report.html`. The same executable works for any Hanmoto operator. Resolve the destination once for every network command.


## Progress

- [x] M1. 2026-12-04. Built the Nix package and verified the YAML schema, diagnostics, precedence, failure codes and direct bearer compatibility through the CLI.
- [x] M2. 2026-12-04. Two disposable Hanmoto deployments with independent databases, Shomei issuers and En policies each accepted a revision 1 publish and returned its own history and viewer URL. The routing regression observes prepare, publish and history on two listeners with separate token files.


## Surprises & Discoveries

2026-12-04. Settei 0.3.0.0 bypasses the public renderer when decoding fails. Carry safe field expectations into a validator so malformed profile objects and URLs have a safe report while retaining their source origins. See [FRIC-24](../friction-log/24-settei-reports-rejected-public-profile-objects-verbatim.md).




## Decision Log

2026-12-04. Adopt the single-format option in the Settei CLI standard. YAML gives this first interface one documented syntax and lets Hanmoto depend directly on the YAML adapter. Server names and addresses are user data.


## Outcomes & Retrospective

The CLI resolves a target once and passes its normalized endpoint to Servant. The Nix package and the two-listener acceptance test used the same executable interface. [FRIC-24](../friction-log/24-settei-reports-rejected-public-profile-objects-verbatim.md) is accepted with a local reporting projection and regression coverage.




## Context and Orientation

The current `configuration` and `parser` in `hanmoto-client/app/Main.hs` resolve the endpoint, token and token file with Settei and optparse-applicative. The endpoint defaults to loopback. `hanmoto-client/hanmoto-client.cabal` declares the client dependencies. The server's `hanmoto-server/app/Main.hs` demonstrates static diagnostic dispatch. Follow the current CLI standard for validation and exits. Keep management authorization on the chosen server. [Haskell Jitsurei CLI overview](mori://shinzui/haskell-jitsurei/docs/cli-overview) · [Settei CLI standard](mori://shinzui/keiro-runtime-patterns/docs/config-settei-cli-standard) · [Settei gotchas](mori://shinzui/keiro-runtime-patterns/docs/config-settei-gotchas) · [ADR 005](../adr/005-gate-management-on-publication-authority.md)


## Plan of Work

M1. Define a typed server list (`servers`) and optional selected name (`server`). Keep profile data in a user-owned YAML file at `${XDG_CONFIG_HOME:-$HOME/.config}/hanmoto/config.yaml`. Include it as the first file source when present; load each explicit `--config PATH` afterward. Missing explicit files are errors. Support configuration without an implicit file by supplying a complete explicit file in a clean home. Never discover an endpoint or issuer from the repository. Example file, with two independently registered public OAuth clients:

```yaml
server: staging
servers:
  - name: staging
    endpoint: https://hanmoto.staging.example.org
    issuer: https://identity.staging.example.org
    client-id: staging-cli
    redirect-uri: http://127.0.0.1:18765/callback
  - name: production
    endpoint: https://docs.example.org
    issuer: https://identity.example.org
    client-id: production-cli
    redirect-uri: http://127.0.0.1:18765/callback
```

Treat `servers` as one typed list setting. A later file supplying the list replaces it as a unit. A file specifying just `server` changes the selection. Reject duplicate or unknown names, unknown fields, malformed URLs, partial browser-client fields and invalid loopback callbacks. Allow an endpoint-only record for direct bearer use. Canonicalize the management base URL consistently across clients (case-insensitive host, default port and trailing slash, retain any deployment path). Reject ambiguous URL components such as userinfo, fragments and query strings. Require HTTPS for remote credential-bearing endpoints; retain loopback development.

Assemble sources once in `hanmoto-client` in low-to-high order: explicit built-in source, files in order, declared environment bindings, then ordered CLI overrides. Bind `HANMOTO_SERVER` and support `--server NAME` as a named spelling of `--set server=NAME`. Preserve order even when the two spellings are interleaved. The pre-existing explicit direct endpoint/token invocation stays directed at its old endpoint, even if a personal default profile exists. An explicit selector combined with an explicit direct endpoint is ambiguous and fails before any request. In named mode accept a deliberately supplied `--token-file` for that invocation; diagnose an ambient legacy bearer or token-file setting rather than silently forwarding it to a selected server. With no explicit selector, legacy credential inputs select the existing direct mode and its current endpoint/default. Document these mode checks separately from precedence within each mode. With neither a selected profile nor legacy credentials, explain how to configure a server.

Use the public single-format parser pieces, a validated environment bindings table, an explicit built-in source and Settei validators. Retain provenance for each file and CLI override, including shadowed settings. Capture flags without logging raw override text. Mark secrets at declaration and only render allowlisted public profile fields, including in malformed-input errors. Implement `--describe-config[-json]`, `--deployment-contract[-json]`, `--explain-config[-json]` and `--check-config` (the bracketed suffix denotes separate flags). Prepare static diagnostics before environment or file I/O. Use `validate` and `validatedDiagnostic` on the runtime path; perform networking only after `DiagnosticContinue`. Exit 2 for usage, 3 for source failures and 4 for resolution/validation failures. Inspect source via Mori and verify released dependencies against the package registry and upstream tags before selecting bounds. [YAML adapter](mori://shinzui/settei/packages/settei-yaml)

M2. Hand off a typed resolved target containing the normalized endpoint, profile label and optional issuer, public client ID and registered redirect URI. Downstream code must use this same target for network destinations, credential scoping and publication identity. Prove profile selection with two test management endpoints and distinct explicit token files before adding interactive login. Document global flag placement and the implicit file location in `docs/user/publish-and-revise.md`.


## Concrete Steps

From the Hanmoto root in `nix develop`, add CLI configuration and routing cases to the suite exercised by `just cli-publish-test`. With the example saved as `/tmp/hanmoto-profiles.yaml` and a clean test home, exercise the new packaged interface:

```bash
just cli-publish-test
nix run .#hanmoto -- --config /tmp/hanmoto-profiles.yaml --check-config
nix run .#hanmoto -- --config /tmp/hanmoto-profiles.yaml --server production --explain-config-json
nix run .#hanmoto -- --config /missing/hanmoto.yaml --describe-config-json
```

The second command validates without credentials or a network call. The third identifies the winning selector, the file providing the server list, and the shadowed selection. The fourth describes the static schema without opening the missing file.


## Validation and Acceptance

Test the example verbatim, a missing default file, explicit missing and malformed files, unknown names, duplicate entries, two ordered files, `HANMOTO_SERVER`, repeated overrides, an invalid winning value and both legacy mode cases. Ensure overridden secrets stay redacted. Assert exit codes and zero outbound requests during diagnostics and conflict handling. With accounts on two servers verify that history/publish on A and B address the selected service; a third unconfigured name makes no request.


## Idempotence and Recovery

Resolving and checking settings are read-only. A mistyped or removed profile fails locally. Editing a personal alias never silently redirects an existing repository binding. Keep credential and repository work isolated until this typed target passes its two-server test.


## Interfaces and Dependencies

This child can start immediately. Define the resolved target and Settei source assembly here. Personal sign-in consumes that type, and repository publishing keys bindings by its normalized endpoint. See [the parent](../masterplans/5-publish-to-multiple-hanmoto-servers-with-personal-sign-in.md) for the integration order.
