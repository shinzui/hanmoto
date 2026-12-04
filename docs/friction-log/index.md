---
okf_version: "0.2"
---

# Files

- [profile.dhall](profile.dhall)

# Friction Entry

- [Keiro seed preview reports a byte-identical gitignore as modified](1-keiro-seed-preview-reports-a-byte-identical-gitignore-as-modified.md) - Repeated module previews reported a write, so the no-drift acceptance check required a Git object comparison.
- [Nagare application schemas lack the Hanmoto cloud resources](10-nagare-application-schemas-lack-the-hanmoto-cloud-resources.md) - The current typed deployment path cannot declare Hanmoto’s private bucket, isolated content route and signing key rotation.
- [The publication gate has no composed runtime binding](11-the-publication-gate-has-no-composed-runtime-binding.md) - The Kikan publication runner records the gate as unavailable when its member shell and service bindings have not landed.
- [Unkai cannot read a workload identity federation credential](12-unkai-cannot-read-a-workload-identity-federation-credential.md) - Unkai 0.1.0.1 rejects the external_account configuration Nagare gives a bucket workload, so Hanmoto exchanges the token itself.
- [An application's service cannot bind an app database](13-an-application-s-service-cannot-bind-an-app-database.md) - Nagare refuses an app database binding on an Application's service, so the API reads the runtime Secret through an external Secret dependency.
- [The default perimeter port was already occupied](14-the-default-perimeter-port-was-already-occupied.md) - An existing container forwarded port 8080 and the first perimeter Hurl run reached that service, returning HTTP 404.
- [The Nix application scope selected the older Relay cohort](15-the-nix-application-scope-selected-the-older-relay-cohort.md) - Nix kept the runtime registry's older Relay packages even with local application registry entries, so the production package constraint failed.
- [Cabal kept the old backfill runtime after a linker flag change](16-cabal-kept-the-old-backfill-runtime-after-a-linker-flag-change.md) - After adding the required threaded runtime, the incremental Cabal build reused the previous executable and the live check failed again.
- [Released Hurl Workbench lacks generated bindings and suite file roots](17-released-hurl-workbench-lacks-generated-bindings-and-suite-file-roots.md) - The pinned v0.1.0.0 workspace rejects two fields described by the newer checkout.
- [Playwright route does not capture a later OAuth redirect](18-playwright-route-does-not-capture-a-later-oauth-redirect.md) - Capturing the one-use callback through page.route left the real authorization exchange running before the moved-callback check.
- [Disposable Nix image builder defaults to one build job](19-disposable-nix-image-builder-defaults-to-one-build-job.md) - The default job limit serialized the uncached Linux dependency build in the ten-vCPU Apple container.
- [Static Nix migration executable retains a GHC reference](2-static-nix-migration-executable-retains-a-ghc-reference.md) - The module example uses justStaticExecutables, but the embedded pg-migrate executable failed the compiler reference check.
- [The openapi3 validator rejects populated nullable object properties](20-the-openapi3-validator-rejects-populated-nullable-object-properties.md) - Data.OpenApi.validateJSON checks a value inside the anyOf [$ref, null] wrapper that Hanmoto's nullableProperties emits against the empty wrapper, so populated nested DTOs cannot be validated in place.
- [The outbox reference publisher targets a newer Shibuya than Keiro 0.22 resolves](21-the-outbox-reference-publisher-targets-a-newer-shibuya-than-keiro-0-22-resolves.md) - The Danwa publisher and the runtime-patterns outbox guide target Keiro 0.26 and Shibuya 0.13, while Keiro 0.22 depends on Shibuya 0.12, whose Adapter has no telemetry field and whose runApp needs the Tracing effect.
- [Reconfiguring a dependency-applied Seihou module reports every managed file as a conflict](22-reconfiguring-a-dependency-applied-seihou-module-reports-every-managed-file-as-a-conflict.md) - seihou run nix-haskell-flake listed ten managed files as conflicts although seihou diff showed them unchanged, because the module had been applied through haskell-keiro-project.
- [Disposable HTTPS fixture needs a DNS certificate name](23-disposable-https-fixture-needs-a-dns-certificate-name.md) - The gateway HTTP client's name validation rejected a fixture certificate with only an IP subject alternative name, delaying the first Kansoku round trip.
- [Settei reports rejected public profile objects verbatim](24-settei-reports-rejected-public-profile-objects-verbatim.md) - Testing bad profile input exposed raw strings in explain output and required a validator boundary.
- [WebKit automation hit a provisional target assertion during session coverage](25-webkit-automation-hit-a-provisional-target-assertion-during-session-coverage.md) - Running the complete Chromium-oriented browser journey with Playwright WebKit interrupted the viewer regression check.
- [Pinned Nix metadata predates the Unicode normalization bounds revision](3-pinned-nix-metadata-predates-the-unicode-normalization-bounds-revision.md) - The retained runtime selected newer Unicode tables and QuickCheck than the nixpkgs revision of the normalization library permitted.
- [Unkai release bounds exclude the retained runtime dependencies](4-unkai-release-bounds-exclude-the-retained-runtime-dependencies.md) - The released SDK initially failed in Cabal and the retained Keiro Nix scope because five declared dependency ranges exclude the versions already shared by the application.
- [Kikan-En has no released Hanmoto publication authorization contract](5-kikan-en-has-no-released-hanmoto-publication-authorization-contract.md) - The application can exercise the authority boundary with fixtures but has no released schema or proof contract to bind to the server.
- [Meibo principal reads omit the accountable agent owner](6-meibo-principal-reads-omit-the-accountable-agent-owner.md) - The current client contract can resolve an active linked principal but does not expose its accountable owner to Hanmoto at publication creation.
- [Generated MultiVerb clients reject an unlisted problem media type](7-generated-multiverb-clients-reject-an-unlisted-problem-media-type.md) - The typed management fixture reached the declared 503 response and the generated client rejected its RFC 9457 body before decoding it.
- [Same-site resource policy blocks relative assets in the opaque iframe](8-same-site-resource-policy-blocks-relative-assets-in-the-opaque-iframe.md) - Chromium rejected authorized relative scripts and styles when the gateway applied same-site CORP to every representation under the required opaque sandbox.
- [Shomei access introspection omits session kind](9-shomei-access-introspection-omits-session-kind.md) - The released introspection payload cannot distinguish interactive, machine, and delegated sessions for a direct Hanmoto caller.
