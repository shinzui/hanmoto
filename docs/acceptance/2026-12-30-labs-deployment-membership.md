# Labs release of deployment membership, 2026-12-30

Labs runs Hanmoto source `c7db8f473b62f44d18344347f8c097fbacb07aa5` as `hanmoto-00018`.
The release adds `hanmoto members add`, `hanmoto members check` and access through linked
teams. [ExecPlan 34](../plans/34-manage-deployment-membership-with-the-hanmoto-cli.md)
defines the behavior. The previous release was `775547421827`, last serving as `hanmoto-00017`.

| Check | Observed |
| --- | --- |
| Linked teams | Two Meibo teams were linked to the policy. The two people and one agent on them already held `member`, so loading the schema admitted nobody new. |
| Schema check | `en-server check-schema` in the running En found 0 orphans across the tenant's 127 live tuples. |
| En tenant | Transaction `tx-69b82eee794e17abfc98974241ff19662bc01019ed908886c50e494bbd7ab040` updated the schema, the En Deployment and the platform stamp. The live `tenant-hanmoto.en` hashes to `72f5777184ce91f9d73c320dacf3fa02605f9fcc1fda8f19e5b650a2066e2a7d`, matching [the source](../../config/publication.en). The other four tenants' schemas did not change. |
| Sign-in during the En restart | The Shomei discovery endpoint returned 200 in all 20 probes. The first of 20 Hanmoto readiness probes failed to connect, and the other 19 returned 200. Probes ran every three seconds or more. |
| Image | `hanmoto:c7db8f473b62` at `sha256:c6da4f49788b3a0affa6dcab02eaaeb91237b6b1212867ef026c04ac4cd47dc8`, published by `tx-1ca408c0f89c8a1e786e82bd015c1678e28e42af31683a28bcc41a4c8bc92561`. |
| Recovery points | The `hanmoto-pg`, `labs-postgres` and `en-hanmoto-db` backup jobs completed within 15 minutes before promotion. |
| Promotion | Transaction `tx-a5e242b46d29ca6df7e3b7b185c06c6a53fc7d7ff7a302d2fd7f0beba5cb7c8e` converged. No migration was pending. The API, gateway and renderer run the published digest, and `hanmoto-00018` serves 100% of traffic. Only the image tag differs from the previous workload settings. All 45 readiness probes returned 200. |

## Live acceptance

An anonymous enrollment returned 401. The operator, an administrator, ran both commands with
a personal CLI sign-in. `members check` on their own ID reported access, direct membership and
team membership. `members add` on the same ID returned `already_member`, a case in which
the server writes nothing.

Not exercised on Labs: enrolling a new person, a member who has access only through a team, and
a caller without `enroller`. The acceptance suites cover these against disposable deployments.
Nobody holds `enroller` on Labs yet. Administrators can enroll.

## Recovery

`hanmoto-00017` can run on the new schema, because its permissions kept their names. Before
loading the previous schema, delete any `enroller` relationships. See
[the runbook](../user/operate-standalone.md#roll-out-the-membership-schema).
