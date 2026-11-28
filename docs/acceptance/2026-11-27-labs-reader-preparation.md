# Labs reader pilot deployment, 2026-11-27

This record covers preparation and deployment for the [member rollout](../plans/18-roll-out-the-hanmoto-member-experience-on-labs.md). Labs configuration and the portal live in mori://tan/tan-ng-labs.

| Check | Observed |
| --- | --- |
| Context and baseline | The Labs operator shell passed the `intranet` context and platform guards for `tan-ng-labs`. Its node is amd64. `hanmoto-00001` served all traffic on image `7767575`, with readiness HTTP 200. |
| Recovery point | Both the application database and the shared PostgreSQL backup jobs reported successful runs before the release review. The November 26 deployment record identifies the previous image and application review. [Previous release](2026-11-26-labs-intranet-deployment.md) |
| En tenant | Review `tx-c7be4324e1cee248d169e28e514f25cad3b58c756babc5c2e6d540195516598b` updated the `hanmoto` tenant schema and rolled En. The deployed schema SHA-256 is `3084b694c1c13ea69c184bc0f10344a4f794572e1c0f223ba305c2664c9fd788`, matching [the Hanmoto source](../../config/publication.en). |
| Shomei | Discovery at `https://auth.labs.topagentnetwork.net` advertises authorization code, refresh tokens and S256. A live unauthenticated authorization request using the registered callback returned 302 to the Labs login page. A dedicated active confidential client is registered for `openid` and `https://hanmoto.labs.topagentnetwork.net/auth/callback`. The API's Nagare runtime secret channel holds its client secret and the separate session encryption key. |
| Image | The native amd64 builder packaged `d79a66a` with the viewer, catalog, publishing and sharing together. The API, gateway and migration executables ran from the image in an Apple Linux container. The migration command listed `hanmoto/0013-browser-sessions`. Image review `tx-e6797f3543729365b96ae7c381fc6e729c5ecc0be18dc45da129ac300d28bb77` published digest `sha256:74d83e0a6e33182f29dc8895c26eaf736abfbbb52bf30898721d2efaf1096757`. |
| Promotion | Review `tx-1da09bb2a2c2d49a5bcb3125f3652b73eeca9888e418018dbd25c4fdbda24a65` ran the successful release migration hook and promoted `hanmoto-00002`. The serving Pod reports the published digest. |
| Database rehearsal | The disposable stack ran the `7767575` server and migrator, published two revisions, and then ran the candidate migration plan through [0013](../../hanmoto-migrations/migrations/application/0013-browser-sessions.sql). The current revision, publication ID and reader role carried forward. Native bearer publishing and the new browser catalog and viewer worked after the upgrade. |
| Portal discovery | The Labs portal source includes a Publications entry on Home and in its sidebar. The setting defaults to off. The workspace type, lint, formatting, generated client and unit checks passed. Chromium verified the Home and sidebar links for an ordinary user in both switch states. |

## Live smoke check

The ready endpoint returned HTTP 200, anonymous requests to the native catalog and
browser session endpoint returned 401, and the guest host returned 404 for the
browser session endpoint. The ready content gateway returned 403 for an invalid
grant. The existing publication URL retained its exact return path through the
viewer login and authorization redirects. A clean Chromium context reached the
Labs page and observed its passkey option. The short-lived login cookie was Secure,
HttpOnly, host-only and SameSite=Lax. Portal discovery was disabled on the running
portal.

Live authenticated passkey completion, access denial with the second account, and a
member’s publishing and sharing journey remain open. The disposable journeys cover
the corresponding Hanmoto behavior.

## Pilot roles

Identify the participants using their verified Shomei subjects. In the `hanmoto`
tenant, grant each ordinary participant `member` on
`publication_policy:hanmoto` as a `person`. Grant `creator` to the intended
publisher. Use a specific pilot publication with a current or labelled revision
and grant Viewer to the entitled reader on that publication. Keep the unrelated
participant as a tenant member without a publication role. A creator's authority
to start a publication and a reader's authority to open it are separate decisions.

Record the expected role and observed screen for each person. Use the same pinned
link for both reader accounts. The entitled reader begins in a clean browser,
completes their passkey sign-in and lands on the pinned revision. Repeat with an
existing Labs session, then repeat with the unrelated account and check that
its viewer contains neither the title nor authored content. Record the serving
revision and the result before opening portal discovery.

## Recovery

If browser sign-in fails after promotion, render the candidate with its browser
client ID omitted to disable browser sign-in while preserving the upgraded
schema. Verify readiness and the native bearer path before relying on that
candidate. Use the previous application revision only after checking its
database compatibility against the recovery point. The portal launch setting
can be removed in its own reviewed deployment.
