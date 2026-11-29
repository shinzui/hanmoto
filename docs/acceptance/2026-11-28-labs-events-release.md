# Labs release of associations and events, 2026-11-28

This record covers the Labs release of Hanmoto `c5e88cc`. That commit adds
[Mori project associations](../plans/6-associate-mori-projects-and-deliver-publication-events.md),
the association feed, and the `hanmoto.v1` fact log with its HTTP feed. Kafka is
disabled: no `hanmoto-worker` runs, so nothing writes the Kafka outbox and the facts
are available only through `GET /v1/events`. Labs configuration lives in
mori://tan/tan-ng-labs. The previous release is
[the reader pilot candidate](2026-11-27-labs-reader-preparation.md), `hanmoto-00002` on
image `d79a66a`.

| Check | Observed |
| --- | --- |
| Preflight | The `intranet` context guard passed for project `tan-ng-labs`, the node `intranet-nagare` was Ready, and the inventory store and the `application:hanmoto` scope had no active transaction or data fence. `hanmoto-00002` on `d79a66a` served all traffic. |
| Upgrade rehearsal | `just member-upgrade-test` used the `d79a66a` server and migrator to create data with disposable Shomei v0.4.0.0 and En `93b4bce`. The `c5e88cc` migrator then upgraded it, and the new server listed and opened the existing publication. |
| Image | The x86 builder built the flake's `dockerImage` from `c5e88cc` and exported `hanmoto-c5e88cc.tar` (SHA-256 `4be68e7dfb7b9b8999a3f83604256d686c197cde0e16401c373356326750c4cd`). In an amd64 Apple container, the server and gateway printed their deployment contracts and the migrator planned 16 Hanmoto migrations. The image has no worker executable. |
| En tenant | Review `tx-8d77e73850bafd79108ece1d3c667d1f1d594aa27bfd27b37f7252590095d942` updated the `hanmoto` tenant schema, rolled En and updated the platform stamp. The live `tenant-hanmoto.en` hashes to `40fb33d845bf8df8229730de859717233f8b7b3735c1365cab555fba20c264ef`, matching [the source](../../config/publication.en). The running release stayed ready, and the Shomei issuer kept answering. |
| Image publication | Review `tx-14dc0b69d06481a12fa468e90c48affd00f0e62830af393251ff362b346ebbe4` published `hanmoto:c5e88cc` at digest `sha256:4fad04be81a5e92cb40f53a4cedb37aef135a01e295436df378618984c5b6f95`. The resource is `publication:app-image-hanmoto-c5e88cc/hanmoto-c5e88cc/oci-image`. |
| Recovery point | The `labs-postgres` and `en-hanmoto-db` backup jobs completed 11 and 7 minutes before promotion. |
| Promotion | Review `tx-787d6c0f83cc0f103bad07e68fc5b2504700b56e0ea10247ad28485def589530` carried the same six operations as the previous release with only the hook identity changed. The release hook applied `0014-project-associations`, `0015-association-changes` and `0016-public-facts` and reported the others already applied. `hanmoto-00003` serves 100% of traffic with the published digest, and the gateway runs `c5e88cc`. |

## Live smoke check

Readiness and liveness returned HTTP 200. Anonymous requests to the catalog, session,
event feed, association feed and association resolver returned 401 problem JSON. The
guest host returned 404 for the browser session endpoint, and the content host returned
403 for an invalid grant. The cluster runs no Hanmoto worker.

The settings carried over from the previous release with only the tag changed.
`HANMOTO_MORI_URL` is unset, so association requests answer `reference_unavailable`
until Mori is bound. The shared registry's resolver accepts only the operator token or a
registry administrator, which can also write to the registry.
mori://shinzui/mori/okf/improvement-requests/concepts/IR-75 asks Mori to let a read principal
resolve references within its visible projects. Until then, Hanmoto stays unbound. `HANMOTO_EVENTS_RETENTION_DAYS` is unset, so facts are kept. No
principal holds `indexer` or `event_reader` yet. Authenticated publishing on this
revision was not exercised.

## Recovery

`hanmoto-00002` on `d79a66a` remains in the release history. Its schema predates
migrations 0014–0016. Those only add tables and widen the activity kind constraint,
so the previous server can run on the upgraded database while ignoring them. Choose the
previous revision only after checking it against the recovery point. To enable Kafka
later, deploy `hanmoto-worker` with `HANMOTO_KAFKA_BROKERS`; it relays the existing fact
log from the start.
