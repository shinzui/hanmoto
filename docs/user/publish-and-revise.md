---
type: Guide
title: "Publish and revise HTML"
description: "Publish a finished HTML bundle, share a pinned review link, and move the current revision safely."
docId: DOC-4
tags: ["publishing", "cli", "revisions"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
---

# Publish and revise HTML

## Choose a server

Save your profiles in `${XDG_CONFIG_HOME:-$HOME/.config}/hanmoto/config.yaml`. An endpoint-only profile supports an explicitly supplied token file.

```yaml
server: staging
servers:
  - name: staging
    endpoint: https://hanmoto.staging.example.org
  - name: production
    endpoint: https://docs.example.org
```

Put global options before the command. Run `hanmoto --check-config` to validate your profiles or `hanmoto --explain-config` to see which settings won. Each `--config PATH` loads a YAML file after the personal file. A file that supplies `servers` replaces the entire list. `HANMOTO_SERVER` overrides the file selection, and the last `--server NAME` or `--set server=NAME` wins on the command line.

```bash
hanmoto --server staging --token-file ~/.config/hanmoto/staging.token publish ./report
hanmoto --server production --token-file ~/.config/hanmoto/production.token publish ./report
```

An explicit named selection requires any bearer token file to be supplied on the command line. Clear ambient `HANMOTO_ENDPOINT`, `HANMOTO_TOKEN`, and `HANMOTO_TOKEN_FILE` for named invocations. Direct automation can continue to use `--endpoint` or the legacy environment settings even with a personal default.

## Publish a review bundle

Use a configured Hanmoto deployment and a Shomei access token for an account with publishing rights. Set `HANMOTO_ENDPOINT` to the management endpoint and `HANMOTO_TOKEN_FILE` to a protected file containing the token. `HANMOTO_TOKEN` and the CLI's `--token-file` option are also supported.

Publish a finished HTML file or a directory with `index.html`. Put CSS, JavaScript, images, and fonts in the directory and reference them by relative paths. Bundle dependencies that would otherwise load from an external CDN.

```bash
result=$(hanmoto publish ./report --title "Queue migration design")
publication=$(jq -r .publication <<<"$result")
revision=$(jq -r .revision <<<"$result")
jq -r .viewerUrl <<<"$result"
```

Send the `viewerUrl` to authorized reviewers. It opens the specific revision. In the standalone viewer, each reviewer enters their own Shomei access token. Keep the publication ID for future updates.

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
