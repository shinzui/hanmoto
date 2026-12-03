# Labs release of the console restyle, 2026-12-02

This record covers the Labs release of Hanmoto `0de80a9`: the restyle of the member
catalog, publication details, publishing form, share dialog and viewer to match the Labs
portal in mori://tan/tan-ng-labs. On `master` the change is `4e98581`. It was released
alone, cherry-picked onto the running `c5e88cc` on branch `release/labs-restyle`, so the
unreleased share listing and publication analytics (migration `0017`) stay off Labs. The
previous release is [the associations and events release](2026-11-28-labs-events-release.md),
`hanmoto-00003` on `c5e88cc`.

| Check | Observed |
| --- | --- |
| Browser journeys | On `4e98581`, `just member-viewer-test`, `just member-publish-test` and `just member-share-test` passed against disposable Shomei v0.4.0.0 and En. |
| Image | The x86 builder built the flake's `dockerImage` from `0de80a9` and exported `hanmoto-0de80a9.tar` (SHA-256 `fb1ea0583f3f48c1a2be1480fb67eca6dc0852e18c91f6e1f9052f823a8b8c02`). In an amd64 Apple container the server and gateway printed their deployment contracts and the migrator listed migrations through `0016-public-facts`. The server binary embeds `theme.css` and both shell policies carry `font-src 'self'`. |
| Image publication | Review `tx-a9058450810bf0064007da42f205096fa54abf4e48388b66524cff00d7778441` published `hanmoto:0de80a9` at digest `sha256:058e7530c0e3b57361209f5764fbd89e3f615474ceef415bd9f5d472e1c86c14`. The resource is `publication:app-image-hanmoto-0de80a9/hanmoto-0de80a9/oci-image`. |
| Settings | The rendered service environment (15 variables) and gateway environment (3) matched the running `hanmoto-00003` exactly. |
| Promotion | Review `tx-6c0823d831f9738b8d45ab0c3667d56c2465a2f98a875808a3faa1fca3cfbaa9` carried the same six operations as the previous release. The release hook reported every migration already applied. `hanmoto-00004` serves 100% of traffic and the gateway runs `0de80a9`. |

## Live smoke check

Readiness and liveness returned HTTP 200. `/viewer/theme.css`, `member.css` and
`viewer.css` answered 200 as `text/css` with `private, no-store`, and
`/viewer/paper-mono.woff2` answered 200 as `font/woff2` with `public, max-age=604800`.
An anonymous catalog request redirected to Labs sign-in. A signed-in visual check was
left to the operator.

## Recovery

`hanmoto-00003` on `c5e88cc` remains in the release history. The schema is unchanged, so
choosing it again needs no recovery point.
