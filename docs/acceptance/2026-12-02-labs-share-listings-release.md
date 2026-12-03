# Labs release of share listings, 2026-12-02

This record covers the Labs release of Hanmoto `069e10a` from `master`. It brings Labs
up to date with `master`:

- [Share listings](../plans/22-list-share-links-across-publications-for-creators-and-administrators.md)
  add `GET /v1/shares` for creators and `GET /v1/admin/shares` for administrators.
- [Per-publication analytics control](../masterplans/4-add-optional-kansoku-analytics-for-hanmoto-artifact-views.md)
  comes with migration `0017-publication-analytics`.
- The gateway's opt-in Kansoku export is included.

The console in mori://shinzui/hanmoto-ui needs the share listings. Its Labs deployment is
mori://tan/tan-ng-labs/plans/29-deploy-the-hanmoto-console-to-labs-after-releasing-hanmoto-s-share-listings.
The Kansoku settings stay unset, so the gateway exports nothing and every publication
keeps the default. The previous release is
[the console restyle](2026-12-02-labs-console-restyle.md): `hanmoto-00004` on `0de80a9`,
which carries only `4e98581` on top of `c5e88cc`.

| Check | Observed |
| --- | --- |
| Preflight | The `intranet` context guard passed for project `tan-ng-labs`, and the node `intranet-nagare` was Ready. The inventory store and the `application:hanmoto` scope had no active transaction or data fence. `hanmoto-00004` on `0de80a9` served all traffic. |
| Upgrade rehearsal | `just member-upgrade-test` used the `0de80a9` server and migrator to create data, with disposable Shomei v0.4.0.0 and En `c8ebdb9`. That En is newer than the Labs En, `93b4bce`. The `069e10a` migrator then upgraded the data, and the new server listed and opened the existing publication. |
| Image | The x86 builder built the flake's `dockerImage` from `069e10a` and exported `hanmoto-069e10a.tar` (SHA-256 `a9a287bdac99b3bb94a53680c6e5918e8bd7767c69cfe2b0af35fef4aed7921e`). In an amd64 Apple container, the server and gateway printed their deployment contracts. The migrator planned kiroku (16), keiro (32) and hanmoto (17), ending at `0017-publication-analytics`. |
| Image publication | Review `tx-c8558f2bed05a4b6ace282c6febe131d633f6cd40706c6fea8a476a33127cfaa` published `hanmoto:069e10a` at digest `sha256:d8a12530acdfbd1d18c90a27b27db5218e38b875b5c4d4155c7b24526c86c56e`. Its only resource is `publication:app-image-hanmoto-069e10a/hanmoto-069e10a/oci-image`. |
| Settings | The rendered service environment (15 variables) and gateway environment (3) matched the running `hanmoto-00004` exactly. After promotion, the declared variables were unchanged. |
| Recovery point | The `labs-postgres` and `en-hanmoto-db` backup jobs completed 2 and 11 minutes before promotion. |
| Promotion | Review `tx-a56ba3ac962abd1a5f282252d8b01c94068d673c270d4fcddacc4066d159c2e8` carried the same six operations as the previous release. The release hook applied `0017-publication-analytics` in 56 ms and reported the others already applied. `hanmoto-00005` serves 100% of traffic with the published digest, and the gateway runs `069e10a`. Neither logged an error. |

## Live smoke check

Readiness and liveness returned HTTP 200. Anonymous `GET /v1/shares` and
`GET /v1/admin/shares` returned 401 problem JSON with code `invalid_credentials`.

An authenticated listing was not exercised here. The acceptance agent's client was
removed after the 2026-11-26 acceptance, and no new credential was made for this probe.
The console's Labs acceptance calls `GET /v1/shares` with a member session.

## Recovery

`hanmoto-00004` on `0de80a9` remains in the release history. Its schema predates
`0017`, which adds only the `hanmoto.publication_analytics` table and widens the activity
kind constraint with `analytics_changed`. The previous server can therefore run on the
upgraded database and ignore them. Choose the previous revision only after checking it
against the recovery point.
