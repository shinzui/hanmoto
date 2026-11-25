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
