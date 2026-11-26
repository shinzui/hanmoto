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

## Authenticated checks

The intranet moved to Nagare 0.30.0 with Shomei v0.4.0.0 later the same day. A fresh service-account token then introspected with `session_kind` `machine`. The acceptance agent is a member and creator of `publication_policy:hanmoto` in the `hanmoto` En tenant, with the operator as its responsible person.

[The deployed runner](../../tests/acceptance/deployed.py) ran from a workstation with only that bearer token, at 18:19 UTC, against publication `pub_01m8chbk5re64sv1gd8c6wz1p5`.

- The CLI published a two-file directory and then a second revision. Each publish staged new bytes, and the API verified them before making the revision visible. The recorded author is `agent:user_01m8ccxpd5es3be8bavgv4ckbx` with its session.
- The API offered a V4 signed PUT URL on `storage.googleapis.com` for the staged object, signed as its own keyless account. The CLI's upload through it succeeded. A PUT with one extra byte, a PUT of the same signature to a `blobs/` path and a PUT without the signature each answered 403.
- A view grant for each revision redirected with 303 and the entry answered 200 from `pub-01m8chbk5re64sv1gd8c6wz1p5.hanmoto-content.topagentnetwork.net`, with a sandboxing content security policy naming the two shell origins and `max-age=29`.
- Publishing identical content appended nothing. History listed two revisions. An anonymous read answered 401.
- The agent's request to move current answered 403. An agent publishes as an editor and moving current needs manage authority.
- After the publishes the bucket held objects under `blobs/` and `manifests/` and none under `staging/`.

A one-off Pod ran as `nagare-wl-hanmoto-gateway` with the gateway's identity mounts, exchanged its token the way the gateway does, and called the storage API: read 200, list 200, write 403, delete 403. The Pod was deleted. Hanmoto's operator account cannot impersonate either workload account.

For the rotation, a reviewed policy change set the key set to a 10 minute period and 5 minute overlap (`tx-858c88f3e79c43c138f461804223349b3f497da43f645e012ca07673095e78ee`). A loop issued a view grant and loaded the entry every ten seconds for 18 minutes. The rotator activated `k2` at 18:25:01. Grants carried `k1` until then and `k2` from 18:25:27, with no restart of either workload. All 104 requests succeeded, and a grant signed with `k1` still verified after the switch. The 24 hour policy was restored (`tx-9b95cf4286a6b3281b106eae8cad2a68c7fe58ec313e95c6cd6521501c5f4ea8`).

## Open

These need the owner's interactive session, which needs a passkey sign-in:

- an interactive person publish and view, and a delegated session;
- a rollback, a guest link, its redemption and its revocation through the share host;
- withdrawal and the cache bound on the live gateway.

Not exercised: a workload restart during a rotation, and a browser load in the viewer shell.

The acceptance agent's service account holds `token-exchange:subject` for the delegated-session check. Remove that account after acceptance. Five test publications titled "Deployment acceptance" remain.
