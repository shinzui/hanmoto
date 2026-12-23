# Labs release of revision thumbnails, 2026-12-18

Labs promoted Hanmoto source `d2f3d4a0f97f6aecd15c2fc5d8986813b708d567` from `master`.
Commit `0ad674f` introduced the thumbnail route. [ExecPlan 33](../plans/33-render-store-and-serve-a-thumbnail-of-each-revision.md)
defines the rollout checks.

| Check | Observed |
| --- | --- |
| Preflight | The `intranet` context guard verified project `tan-ng-labs` with Labs-scoped credentials. The node was Ready. Hanmoto had no active transaction or data fence. Revision `hanmoto-00012` served all traffic. |
| Recovery points | The `en-hanmoto-db` and `labs-postgres` backup jobs completed at 11:33:24 and 11:43:14 UTC, before promotion. |
| Published image | The native amd64 build produced `hanmoto:d2f3d4a0f97f` at `sha256:138e9181e49ee6dd60b1a927f121af8acda72c9f37ad3840f3f5dfa70dfc2b9c`. Image transaction `tx-aeda43b98ff0a2e4512c3d8be9802398b3c3f28a3432db860649059c8213bf6f` converged. |
| Renderer isolation | The credential-free Job `hanmoto-renderer-smoke-d2f3d4a` ran `hanmoto-renderer --capture-self-test` on `intranet-nagare` as UID 65532 with one CPU and 1 GiB. Chromium 161.0.8219.4 passed fixture colors, private namespaces and sandbox checks. A timed-out browser exited, and the next capture succeeded. |
| Renderer access | The private renderer Service listens on port 8082. The renderer's bucket identity has `roles/storage.objectViewer` and workload federation for its own Kubernetes account. The dedicated renderer token is shared with the API. |
| Migration and promotion | Transaction `tx-fab9be6fc288bf4a4440961d3c676351daf54ae5e6ae395210b6124481becd40` converged. Its pre-deploy hook applied `0018-revision-thumbnails` in 36 ms. The API, gateway and renderer are Ready on the published digest, with `hanmoto-00013` serving 100% of traffic. Inventory observation confirmed no active transaction or data fence. |
| Cutover | Five-second probes of `/health/ready` returned 503 at 11:45:27, 11:45:32 and 11:45:37 UTC. The neighboring samples at 11:45:22 and 11:45:43 returned 200. After promotion, both `/health/live` and `/health/ready` returned 200. |

## Live acceptance

`just deployment-render-test` passed with Nagare 0.33.0 for both configurations.
The Labs acceptance publisher used `hanmoto publish` to publish
`docs/artifacts/hanmoto-architecture.html`. An authenticated request returned a
640×400 WebP of 22,984 bytes with ETag `"f371d438e35468e7cf59fc3569889e10"`.
The heading and 版元 glyphs were legible. A conditional request using that ETag
returned a bodyless 304 with the same ETag.

```http
GET /v1/publications/pub_01ma4fjd4fesmt8gbp7jpapaf2/revisions/rev_01ma4fjdrqegf9r8tkxnsmaeh8/thumbnail
```

## Backfill

The table contained 11 pending historical revisions at the first post-promotion
check. At the rollout follow-up, all 11 historical revisions and the new
acceptance revision were ready.

The one-day count ran at 11:48:10 UTC on 2026-12-19, 24 hours, 2 minutes,
and 9 seconds after rollout verification.

| Revision cohort | Ready | Pending | Failed |
| --- | ---: | ---: | ---: |
| Published before rollout | 8 | 0 | 0 |
| Published since rollout | 1 | 0 | 0 |

A read-only reconciliation found that publication erasures before the one-day
check accounted for the three removed historical thumbnails. Every still-eligible
historical revision had a thumbnail row, and the thumbnail cleanup queue was empty.

## Recovery

Migration `0018` adds thumbnail state and cleanup tables. If capture needs to stop,
plan a deployment with `HANMOTO_NAGARE_RENDERER_SECRET` unset. The server can still
serve and delete stored thumbnails, and the queue retains pending revisions.
