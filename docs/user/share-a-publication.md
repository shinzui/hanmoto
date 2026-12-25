---
type: Guide
title: "Share a publication with a guest"
description: "Create, pin, and revoke guest links for a published revision."
docId: DOC-5
tags: ["sharing", "cli", "access"]
generated:
  by: codex-cli/gpt-6.2-sol
  at: "2026-11-25T18:25:08Z"
---

# Share a publication with a guest

Use the [publishing guide](publish-and-revise.md) to get the publication and revision IDs. The deployment must have a guest share origin configured. Your account needs external-sharing permission for an external link.

For signed-in members, grant a role on one publication with
`hanmoto roles grant --publication PUB --principal PRINCIPAL --role viewer`
or grant a role on its [collection](publication-api.md#collections) to
share all its publications. Send the original viewer URL. The recipient
uses their own account.

## Share a fixed revision

```bash
result=$(hanmoto share create --external --publication "$publication" \
  --revision "$revision" --expires-in 86400)
share_id=$(jq -r .share <<<"$result")
jq -r .url <<<"$result"
```

Send the returned URL to the guest. Anyone holding it can redeem it while it is valid, so keep it out of logs and public channels. The response returns the URL once. If you supplied an `--operation-key` and lost the response, repeat the same request with that key to recover the share ID, then revoke it and issue a new link.

Omitting `--revision` pins the link to the current revision at creation. Use `--follow-current` when the same link should show future revisions. A new publish reports the number of active external follow-current links affected by a current change. Share lifetime defaults to seven days and is configurable by the operator.

## Revoke access

```bash
hanmoto share revoke --publication "$publication" "$share_id"
```

Revocation takes effect for new visits immediately. An already-issued content grant can remain usable until its expiry. The guest shell shows this bound. A withdrawn pinned revision becomes unavailable instead of moving its guest link to a replacement revision. [Share lifecycle decision](../adr/007-record-share-lifecycle-and-bound-redemption.md)
