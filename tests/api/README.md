# Management API checks

Run `just api-perimeter-server` from the development shell. It starts a
standalone server on `http://127.0.0.1:8080` with a disposable PostgreSQL
database and the browser origin `https://ui.hanmoto.test`. Run
`just api-perimeter` from another terminal. Stop the server with Ctrl-C or
send SIGTERM to the Hanmoto PID recorded in the printed scratch directory.
The perimeter suite requires no credentials. If port 8080 is in use, pass an
available port to both recipes, for example `just api-perimeter-server 18080`
and `just api-perimeter 18080`.

The `publications` recipe creates, retitles and erases a publication. Point it
at a disposable standalone stack with real Shomei and En. Supply a Shomei
person token whose subject holds the `creator` relation on
`publication_policy:hanmoto`. Export it as `HANMOTO_TEST_PERSON_TOKEN` and pass
a fresh `pub_` TypeID as `publication_id` on every run.

```bash
hurl-workbench --workspace hurl-workbench.dhall test recipe publications \
  --allow-mutating --variable base_url=http://127.0.0.1:8080 \
  --variable publication_id=<fresh-publication-id>
```

The mutating `collections` recipe uses the same stack and creator token.
Pass a fresh `col_` TypeID as `collection_id`. It checks creation and delete
replays, rename, listing, roles, activity and the final missing collection.

The read-only `collaborators`, `shares` and `labels` recipes take an active
publication ID as `publication` and a management bearer token through
`HANMOTO_TEST_MANAGER_TOKEN`. To run them locally, pass the standalone server
origin as `base_url`.

Run the mutating `collection-journey` recipe through `just interface-test`.
The runner creates the people, team, agent and credentials on its temporary
stack and runs the person upload first so the fixture files are available.
