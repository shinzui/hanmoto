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
logout isolation between two endpoints sharing the same issuer.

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
