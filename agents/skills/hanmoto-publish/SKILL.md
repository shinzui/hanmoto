---
name: hanmoto-publish
description: Publish a finished HTML file or bundle to Hanmoto, inspect its revisions, or move its current revision with the Hanmoto CLI.
---

# Publish with Hanmoto

Use `hanmoto --explain-config` to check the selected deployment. Profiles live in
`${XDG_CONFIG_HOME:-$HOME/.config}/hanmoto/config.yaml`. Put `--server NAME` before
the command to override the default. An interactive publisher can sign in with
their own browser-enabled profile. For automation, use the caller's explicit
`--token-file`, or use `HANMOTO_TOKEN` with the legacy direct endpoint workflow.
Keep credentials out of command output and transcripts.

Publish a single HTML file or a directory with an `index.html` entry. Keep assets
inside the directory and reference them by relative paths.

```bash
hanmoto publish report.html --title "Weekly report" --expected-current none
hanmoto publish ./report --publication "$publication" --expected-current "$revision"
hanmoto revisions --publication "$publication"
hanmoto revisions --publication "$publication" --label reviewed
hanmoto current set "$previous_revision" --publication "$publication" --expected-current "$revision"
```

If the user wants a tracked publication, remember its binding on the selected
deployment and commit `hanmoto.publications.json`. For a bound input, reuse its
current precondition and keep the same input and account for interrupted retries.
If only another endpoint has a binding, get the user's choice at the CLI prompt.

Read `publication`, `revision`, `sequence`, `digest`, and `viewerUrl` from JSON stdout.
Use `--no-set-current` when the intended deliverable is a revision for review.
If stderr reports `current_conflict`, inspect `actualCurrent` and the revision history
before choosing whether to retry with a new precondition.

To make the publication citable from a Mori project, add `--project` and `--slug`.
The project may be an alias; Hanmoto stores Mori's canonical project. The slug is
lowercase letters and digits joined by single hyphens and must be unique in the project.

```bash
hanmoto publish ./explainer --title "Cross-team initiatives" \
  --project mori://shinzui/kikan --slug cross-team-initiatives
hanmoto associate --publication "$publication" --project mori://shinzui/kikan --slug cross-team-initiatives
hanmoto dissociate --publication "$publication"
```

Cite the returned `moriUri`, which pins the published revision. If the publish
succeeds but `associationFailure` is present, the command exits 1 with the revision
published. Retry with `hanmoto associate`, passing `associationFailure.operationKey`
as `--operation-key`. `slug_taken` means another publication uses the slug. Moving or
dissociating an associated publication needs a manager.

Give authorized viewers the returned pinned `viewerUrl` or the named server’s `currentViewerUrl`. The member shell obtains a
grant for that specific revision. Use an approved guest sharing command when the
service exposes it and the user authorizes external sharing.

With authorization, grant named access using `hanmoto roles grant --publication PUB
--principal PRINCIPAL --role viewer`. Verify with `hanmoto roles list --publication PUB`
and remove a direct grant with `hanmoto roles revoke` using the same principal
and role. A deployment operator handles enrollment. For a new publication use
`hanmoto publish PATH --collection COLLECTION` when the agent has Editor or higher
on the collection. An agent can move an existing publication with `hanmoto collection
add COLLECTION --publication PUB` only if it also manages the publication.
Check `hanmoto roles list --publication PUB --inherited` for collection access.
