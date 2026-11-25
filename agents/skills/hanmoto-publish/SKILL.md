---
name: hanmoto-publish
description: Publish a finished HTML file or bundle to Hanmoto, inspect its revisions, or move its current revision with the Hanmoto CLI.
---

# Publish with Hanmoto

Use the caller’s Shomei access token through `HANMOTO_TOKEN` or `--token-file`.
Use `HANMOTO_ENDPOINT` or `--endpoint` for the management service. Keep credentials
out of command output and transcripts.

Publish a single HTML file or a directory with an `index.html` entry. Keep assets
inside the directory and reference them by relative paths.

```bash
hanmoto publish report.html --title "Weekly report" --expected-current none
hanmoto publish ./report --publication "$publication" --expected-current "$revision"
hanmoto revisions --publication "$publication"
hanmoto revisions --publication "$publication" --label reviewed
hanmoto current set "$previous_revision" --publication "$publication" --expected-current "$revision"
```

Read `publication`, `revision`, `sequence`, `digest`, and `viewerUrl` from JSON stdout.
Use `--no-set-current` when the intended deliverable is a revision for review.
If stderr reports `current_conflict`, inspect `actualCurrent` and the revision history
before choosing whether to retry with a new precondition.

Give authorized viewers the returned `viewerUrl`. The member shell obtains a
grant for that specific revision. Use an approved guest sharing command when the
service exposes it and the user authorizes external sharing.
