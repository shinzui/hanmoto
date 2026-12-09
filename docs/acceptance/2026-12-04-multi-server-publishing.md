# Multi-server publishing acceptance, 2026-12-04

## Disposable deployments

The Hanmoto CLI and service builds use package version `0.1.0.0`. The management
tests provisioned two separate loopback services, databases, Shomei issuers and
En policies. Each received the request made with its own profile and token. Each
returned a different publication ID for the same source path. A collaborator
using another alias in a fresh clone updated the first deployment without
moving current on the second. Retrying ambiguous create and publish requests
recovered the reserved identity and original receipt. The losing stale update
returned `current_conflict`.

The native client registered a public Shomei application and completed the
browser callback, then published revision 1. The management API returned the
signed-in person as Owner. A deployment member without creator access received
`permission_denied`. On macOS, a disposable Keychain verified warm reuse,
concurrent rotation through two aliases, recovery as the original account and
logout isolation between two endpoints sharing the same issuer. The packaged
x86-64 Linux CLI passed those storage, rotation and logout checks with a real
GNOME Keyring Secret Service in a Linux container and a fixture OAuth issuer.

## Member viewer

The CLI used a loopback management endpoint while the server emitted HTTPS
links on `app.hanmoto.test`. The viewer authenticated an ordinary member with
Viewer on the publication. The pinned link opened the labelled first revision,
with visible text “First member revision” and its linked stylesheet. The current
link opened the second revision, with visible text “Second member revision.”
An unrelated member saw neither the publication title nor its content.

| Browser | Publication | Pinned revision | Pinned grant | Current revision | Current grant |
|---|---|---|---|---|---|
| Chromium 159.0.8154.6 | 200 | 200 | 200 | 200 | 200 |
| WebKit 27.2 | 200 | 200 | 200 | 200 | 200 |

Both browser engines sent the configured viewer Origin for grant requests
and omitted Referer. The content rendered in the isolated iframe with
`sandbox="allow-scripts"`. WebKit's original Fetch mode sent `Origin: null`
in a no-referrer probe. [Fetch Standard](https://fetch.spec.whatwg.org/#append-a-request-origin-header)

## Labs pilot before the viewer release

The publisher used their own Labs browser sign-in. The first publish created
revision 1 and a Git binding. A warm invocation used the same binding and
expected current revision to publish revision 2. The current URL is
[Hanmoto Labs pilot](https://hanmoto.labs.topagentnetwork.net/publications/pub_01m91hg9kpegytg94f6ay9bxkf).
The publisher used an existing Labs account with deployment administrator
access. The disposable reader held ordinary membership and later received
Viewer on this publication only.

The serving revision was `hanmoto-00006` on image `069e10a`. Before the Viewer
grant, Chromium 159.0.8154.6 received 403 on publication and revision requests.
The page showed neither the title nor an iframe. After the Viewer grant,
Chromium opened the CLI-emitted revision 1 link from a clean browser and
then reloaded in the same browser. The publication, revision, grant, authored
entry and stylesheet returned 200. The entry displayed “Published from the
Hanmoto CLI with a personal Labs account.” After revision 2, the current URL
displayed “Updated from the same Hanmoto CLI repository binding” with the linked
stylesheet.

WebKit 27.2 with the same ordinary Viewer role reached the publication and
current revision with 200, then received 403 on the grant and rendered no
iframe. This check used a viewer session established through the disposable
account's browser login. It reproduced the original failure on the live
serving revision.

## Labs rollout and repeat check

The Linux/amd64 archive for source `ff45433f0cb9` had SHA-256
`f29d660b25a708f98144af9c729e055dfe112327961a93becd19e726f30c9c71`.
The image transaction `tx-c1313e400efe1835032e9f6f3185a0dadae81124f2c606165524d95db07640d0`
published digest `sha256:ba715ca2fb2fdc87efbbd57028db742bea18a4e638d9ee40087156485b93ceb8`.
The application transaction `tx-b104338207054c5cff33932d9172a16fe7639ef0275af0e731f63427194f0cd4`
promoted `hanmoto-00007` to 100% of traffic. The release hook succeeded and
readiness returned 200. The gateway runs the same image tag.

After rollout, both Chromium 159.0.8154.6 and WebKit 27.2 received 200
for publication, current revision, grant, authored entry and stylesheet.
Each rendered “Updated from the same Hanmoto CLI repository binding” and
the stylesheet color. After the disposable Viewer's grant was removed, the
current publication and revision returned 403 again. Its temporary member
relation and test credential were removed after the check.

## Labs ordinary-creator acceptance, 2026-12-09

Labs served `hanmoto-00009` on image `e206ffb22fb1` at
`https://hanmoto.labs.topagentnetwork.net`, the management and viewer origin.
Readiness returned HTTP 200. The packaged macOS CLI was version `0.1.0.0`
from `83d760796cb6`. It used the existing public client and registered
loopback callback.

A disposable Shomei person with Labs Hanmoto membership and creator access
completed the browser sign-in and created revision 1. Hanmoto reported
`create_publication` in the session, omitted `administer`, and returned the
same person as Owner. Using the saved Keychain login and committed Git
binding, the CLI published revision 2 to the same publication without
opening a browser. The CLI emitted these links. [Pinned revision 1](https://hanmoto.labs.topagentnetwork.net/publications/pub_01m9dj4vgmetnbxyn6dfs9dqbd/revisions/rev_01m9dj4vmwe7crjchpkxh9argp) · [Current publication](https://hanmoto.labs.topagentnetwork.net/publications/pub_01m9dj4vgmetnbxyn6dfs9dqbd)

A separate ordinary member initially received 403 on publication and
revision requests, with no title or authored frame. A Viewer grant for this
publication alone let the reader open the emitted links. The pinned link
rendered “Ordinary Hanmoto creator revision 1.” The current link rendered
“Ordinary Hanmoto creator revision 2.” The stylesheet rendered on each check,
including a warm reload. WebKit used a viewer session established by
signing in as the same reader in Chromium.

| Link | Browser | Publication | Revision | Grant | HTML | Stylesheet |
|---|---|---|---|---|---|---|
| Pinned revision 1 | Chromium 159.0.8154.6 | 200 | 200 | 200 | 200 | 200 |
| Current, revision 2 | Chromium 159.0.8154.6 | 200 | 200 | 200 | 200 | 200 |
| Current, revision 2 | WebKit 27.2 | 200 | 200 | 200 | 200 | 200 |

Revoking Viewer restored 403 on publication and current revision. The
temporary Hanmoto grants and Keychain login were removed and both disposable
Shomei accounts were retired. The publication remains private.

On the same checkout, `cli-publish-test`, `publish-recovery-test`,
`repository-publish-test`, `member-native-test`, `member-viewer-test` in both
engines, `member-publish-test`, `browser-isolation-test` and `docs-check` passed.
