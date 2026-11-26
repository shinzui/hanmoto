# Labs intranet deployment, 2026-11-26

Evidence for M1 of [the deployment plan](../plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md). Hanmoto `7767575` runs on the Nagare 0.29.0 intranet context of mori://tan/tan-ng-labs (project `tan-ng-labs`, base domain `labs.topagentnetwork.net`). Declarations are [`nagare/`](../../nagare/Config.hs) at the commit that adds this file.

## Accepted reviews

| Step | Inventory transaction | Result |
| --- | --- | --- |
| Content domain zone | `tx-1dddb9eff24ad7735020eb69d31f629f5063c2f5f0917a8f6d411217377d0952` | Zone `nagare-content-hanmoto-content-topagentnetwork-net`. Every other cloud resource planned zero mutations. |
| En tenant `hanmoto` | `tx-91229aa2e21d52e099b1552e8b1c5971d4564068354f19d1e9cb3b01b8f8b032` | Database `en-hanmoto-db`, migration Job completed, En restarted. |
| Bucket | `tx-153bbc6c24b44ab5c80bcf50bb7f36820727aa64c958928aa6c9886de9054d6b` | `hanmoto-publications`, backend `gcs`, two Kubernetes accounts, no key. |
| Bucket cloud stage | `tx-1540b1d7d679bfefb7e996541d41a2130714bee67235b4f576b110689b823c0f` | Google bucket, workload identity pool and provider, two Google service accounts. |
| Key set | `tx-cbc802dd6ef15de485f3a7582c0323e7b760052b81f5508fcd02463820964994` | `hanmoto-view-grants`, period 24h, overlap 2h, `k1` active and `k2` next. |
| App database | `tx-8368706eace089ca379a57172e6c0c641fc8d1ae0796ccc48bf15f5226de1a47` | `hanmoto-pg` on `labs-postgres`, runtime and migration users. |
| Image | `tx-e519bb3372be5766734b1343023ae2d8d1139d9fb18cb5168f92d1d90807beb7` | `publication:app-image-hanmoto-7767575/hanmoto-7767575/oci-image`, linux/amd64. |
| Application | `tx-71394b482b8e9d27f76d5f2a0b7451db68815451d7efe6ee8dd4bce164e2ca3a` | Hook `hanmoto-migrate` completed, then the service and the gateway became ready. |

A platform plan after the tenant and domain stages, and again after the bucket stages, listed no operations.

## Observed

- `nagarectl domains check` reports `delegation: matches` for `hanmoto-content.topagentnetwork.net`. The delegation is one NS record in `topagentnetwork-net-zone` of project `tan-ng-prod`, added with gcloud.
- Bucket `tan-ng-labs-intranet-hanmoto-publications`: public access prevention enforced, uniform bucket-level access, versioning off, one lifecycle rule deleting `staging/` objects after one day.
- `https://hanmoto.labs.topagentnetwork.net/health/ready` and `/health/live` answer 200. Readiness checks the migrated database as the runtime user.
- Certificates `hanmoto.labs.topagentnetwork.net`, `hanmoto-share.labs.topagentnetwork.net` and the wildcard `nagare-content-hanmoto-gateway` are Ready.
- `https://pub-test.hanmoto-content.topagentnetwork.net/~g/invalid/` reaches the gateway over verified TLS and answers 403 for the invalid grant.
- The gateway Deployment runs as `nagare-wl-hanmoto-gateway`. Its environment holds the bucket and key set variables and no database, Shomei or En setting. Its mounts are the key set directory and the identity directory.
- The bucket's IAM policy grants `roles/storage.objectUser` to the API's Google account and `roles/storage.objectViewer` to the gateway's, and names no public member. Each account admits only its own Kubernetes account as a workload identity user. The API's account may also create tokens as itself, which signing needs. Neither account has a user-managed key.
- Both workloads exchange their identity token for Google credentials at startup and stop if the exchange fails. Both are running.
- A `client_credentials` token for a service account with scope `hanmoto:publish` introspects as active with issuer `https://auth.labs.topagentnetwork.net`, audience `nagare-access` and that scope. The reply has no `session_kind`. The API answers that token with 503 `authorization_unavailable` and an anonymous call with 401.

## Open

The platform Shomei predates session-kind introspection (mori://shinzui/shomei/okf/improvement-requests/concepts/IR-1, released in v0.4.0.0). No caller can authenticate until the intranet runs it, so these have not been observed:

- a publish, a signed PUT from an unprivileged client, and reading the staged bytes back through Unkai;
- a refused write with the gateway's identity;
- a viewer load and a guest redemption through the gateway route;
- a key rotation under traffic;
- an interactive person session, which also needs a passkey sign-in.

The acceptance agent's service account holds `token-exchange:subject` for the delegated-session check. Remove that account after acceptance.
