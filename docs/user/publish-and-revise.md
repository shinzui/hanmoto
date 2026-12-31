---
type: Guide
title: "Publish and revise HTML"
description: "Publish a finished HTML bundle, share a pinned review link, and move the current revision safely."
docId: DOC-4
timestamp: 2026-12-31T17:44:00Z
tags: ["publishing", "cli", "revisions"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
---

# Publish and revise HTML

## Choose a server

Install the `hanmoto` package or run it from this checkout with Nix.

```bash
nix profile install .#hanmoto
nix run .#hanmoto -- --server staging publish report.html
```

Save the public settings from your operator in `${XDG_CONFIG_HOME:-$HOME/.config}/hanmoto/config.yaml`. Endpoints and issuer URLs use HTTPS outside loopback. A profile for browser sign-in includes the public client ID and its exact registered loopback callback.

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
```

Put global options before the command. Run `hanmoto --check-config` to validate your profiles or `hanmoto --explain-config` to see which settings won. Each `--config PATH` loads a YAML file after the personal file. A file that supplies `servers` replaces the entire list. `HANMOTO_SERVER` overrides the file selection, and the last `--server NAME` or `--set server=NAME` wins on the command line.

The first interactive command for a browser-enabled profile opens your system browser. Sign in with a deployment member account. Ask the operator for creator access if you need to start a publication. Later commands renew the login using macOS Keychain or Linux Secret Service. On Linux, have an unlocked Secret Service session and a desktop browser. When installing outside Nix, make `secret-tool` and `xdg-open` available on your path.

Run `hanmoto --server staging auth logout` to clear that profile's saved login. Sign in again to switch accounts.

An endpoint-only profile uses an explicit token file. Clear ambient `HANMOTO_ENDPOINT`, `HANMOTO_TOKEN`, and `HANMOTO_TOKEN_FILE` for named invocations. Direct automation can keep using `--endpoint` or the legacy environment settings with a personal default.

```bash
hanmoto --server production --token-file ~/.config/hanmoto/production.token publish ./report
hanmoto --endpoint https://ci.docs.example.org --token-file /run/credentials/hanmoto publish ./report
```

## Publish a review bundle

Publish a finished HTML file or a directory with `index.html`. Put CSS, JavaScript, images, and fonts in the directory and reference them by relative paths. Bundle dependencies that would otherwise load from an external CDN.

```bash
result=$(hanmoto publish ./report --title "Queue migration design")
publication=$(jq -r .publication <<<"$result")
revision=$(jq -r .revision <<<"$result")
jq -r .viewerUrl <<<"$result"
```

The publish result includes `viewerUrl` for the pinned revision. When you publish through a named profile, the CLI also reports `currentViewerUrl`, which follows the publication's current revision. Grant a member Viewer access through the publication's access controls before sharing the link. A browser-enabled viewer opens the authored HTML after that member signs in. A bearer-only viewer asks them for their own access token. For browser uploads, open `/manage/new` at your deployment's viewer origin.

To publish a **new** page into a shared collection, add `--collection col_…`
to `hanmoto publish`. You need creator rights and Editor, Manager or Owner
on the collection. For an existing publication use
`hanmoto collection add COLLECTION --publication PUB` with management
authority. If a worktree publish is interrupted, retry with the same
account, input and options, including the collection.

## Remember publications in Git

On the first interactive publish, accept the prompt to remember the input on the selected deployment. Commit `hanmoto.publications.json`, then a colleague can publish the next revision from a fresh checkout using their own account and local alias for that deployment. The same input can have another binding on a second deployment after you confirm it.

```bash
hanmoto --server staging publish report.html
git add hanmoto.publications.json
git commit -m 'docs: track report publication'
hanmoto --server production publish report.html
```

To adopt an existing publication, find its ID with `hanmoto list`, which prints every active publication you can see on the selected deployment as JSON, newest change first. Narrow it with `--query TEXT` (a title substring), `--status active|archived` and `--relation any|owned|managed|editable|granted`. Use `--relation granted` for publications visible through roles assigned to you or your teams on the publication or its collection. The default `any` includes publications visible through deployment administration.

```bash
hanmoto --server staging list --query report | jq -r '.[] | "\(.publication)\t\(.title)"'
```

Then run `hanmoto --server staging publish report.html --publication PUB` and confirm the displayed publication, endpoint and current revision. Inside a worktree you can run from a subdirectory. Outside a worktree every invocation publishes one-off unless you supply an existing publication ID.

Keep the original input, account and options when retrying an interrupted tracked publish. The CLI saves the operation privately and uses the original publication and revision precondition. If a competing publish changed current, inspect history on that same server and use `--expected-current` with the revision you reviewed.

## Review and promote the next revision

Publish against the current revision you expect. Add `--no-set-current` when you want a draft. Reviewers need history permission to open a draft unless it has a label.

```bash
draft=$(hanmoto publish ./report --publication "$publication" \
  --expected-current "$revision" --no-set-current \
  --message "Explain the rollback thresholds")
draft_revision=$(jq -r .revision <<<"$draft")
jq -r .viewerUrl <<<"$draft"
```

After review, promote the draft while checking that current still points to the revision you started from.

```bash
hanmoto current set "$draft_revision" --publication "$publication" \
  --expected-current "$revision"
```

The `current_conflict` error includes `actualCurrent`. Inspect it and the history before retrying.

```bash
hanmoto revisions --publication "$publication"
hanmoto current set "$revision" --publication "$publication" \
  --expected-current "$draft_revision"
```

The last command rolls back the current pointer to the first revision. Both revisions keep their original identities and content. [CLI publishing check](../../hanmoto-server/test/CliAcceptance.hs)

## Cite a publication from a Mori project

Associate a publication with a Mori project to give it a portable reference. Supply the project and a slug when you publish, or later with `hanmoto associate`. You need publishing rights on the publication and the `publisher` relation on the project in En.

```bash
result=$(hanmoto publish ./explainer --title "Cross-team initiatives" \
  --project mori://shinzui/kikan --slug cross-team-initiatives)
jq -r .moriUri <<<"$result"
```

The `moriUri` names the published revision, for example `mori://shinzui/kikan/publications/cross-team-initiatives/revisions/1`. Drop the `/revisions/1` suffix to refer to the current revision. The reference grants no access; readers still need permission to open the publication.

Hanmoto asks Mori for the canonical project when you associate, so an alias and its canonical name share one set of slugs. A slug is lowercase letters and digits joined by single hyphens, at most 96 characters, and is unique within its project. Publishing without a project never contacts Mori. If Mori is unavailable during a combined publish, the revision is still published, the result carries `associationFailure`, and the command exits 1. Retry the association with the key it reports.

```bash
hanmoto associate --publication "$publication" \
  --project mori://shinzui/kikan --slug cross-team-initiatives \
  --operation-key "$(jq -r .associationFailure.operationKey <<<"$result")"
```

Only an owner or manager can move an associated publication to another slug or remove it with `hanmoto dissociate`. Erasing a publication frees its slug. [Association check](../../hanmoto-server/test/AssociationTest.hs)
