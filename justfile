# Run from the repository root. Install the verified DSL release into .bin first.
build:
    cabal build all

test:
    cabal test all

format:
    nix fmt

docs-check:
    okf validate docs/user --strict --profile docs/user/profile.dhall --profile-enforce --log-enforce
    okf validate docs/capabilities --profile docs/capabilities/profile.dhall --profile-enforce --log-enforce

# Required by the nix-haskell-flake process-compose create_schema process.
# Create the database for the separate migration job.
create-database:
    #!/usr/bin/env bash
    set -euo pipefail
    : "${PGDATABASE:?Enter nix develop first}"
    exists=$(psql -X -d postgres --set=db="$PGDATABASE" -tA <<'SQL'
    SELECT 1 FROM pg_database WHERE datname = :'db';
    SQL
    )
    if [ "$exists" != "1" ]; then createdb -- "$PGDATABASE"; fi

# Install the workspace's released DSL from outside the application project.
keiro-tool:
    #!/usr/bin/env bash
    set -euo pipefail
    root="$PWD"
    scratch="$(mktemp -d)"
    trap 'rmdir "$scratch"' EXIT
    cd "$scratch"
    cabal install keiro-dsl-0.22.0.0 --index-state=2026-10-27T18:24:47Z --installdir="$root/.bin"
    "$root/.bin/keiro-dsl" --help >/dev/null

keiro-check:
    mkdir -p .artifacts
    .bin/keiro-dsl check domain/hanmoto.keiro-workspace --min-language 6 --deny-warnings --coverage-report .artifacts/keiro-coverage.json --report-out .artifacts/keiro-check.json

keiro-scaffold: keiro-check
    .bin/keiro-dsl scaffold domain/hanmoto.keiro-workspace --out hanmoto-core/src --runtime-package hanmoto-core --goldens domain/golden-payloads

# Historical golden output is resolved relative to the workspace manifest directory.
keiro-diff:
    mkdir -p .artifacts domain/golden-payloads
    .bin/keiro-dsl diff domain/hanmoto.keiro-workspace --since HEAD --explain --emit-goldens golden-payloads --report-out .artifacts/keiro-diff.json --replay-impact-out .artifacts/replay-impact.json

keiro-conformance:
    cabal test keiro-hanmoto-conformance:conformance --test-options=--behavior-complete

# Build first: stdout from the executable is schema JSON only.
openapi:
    cabal build hanmoto-openapi
    mkdir -p docs
    "$(cabal list-bin hanmoto-openapi)" > docs/openapi.json.tmp
    mv docs/openapi.json.tmp docs/openapi.json

openapi-check:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build hanmoto-openapi
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    "$(cabal list-bin hanmoto-openapi)" > "$tmp"
    diff -u docs/openapi.json "$tmp"

test-tools:
    hurl-workbench --version
    hinagata --version
    hurl-workbench --workspace hurl-workbench.dhall doctor

api-validate:
    hurl-workbench --workspace hurl-workbench.dhall validate

api-render:
    hurl-workbench --workspace hurl-workbench.dhall render workflow health

api-test $base_url="http://127.0.0.1:8080":
    hurl-workbench --workspace hurl-workbench.dhall test suite smoke --variable base_url="$base_url"

fixture-plan $name="bootstrap":
    bash scripts/keiro-test-env --check-config
    bash scripts/keiro-test-env fixture plan "$name" --json

fixture-load $target $name="bootstrap":
    bash scripts/keiro-test-env fixture load "$name" --target-database "$target" --json

fixture-with $name="bootstrap":
    bash scripts/keiro-test-env db with --fixture "$name" -- bash -euo pipefail -c 'value=$(psql -X -tAc "SELECT value FROM hinagata_bootstrap.marker WHERE id = 1"); test "$value" = ready; printf "%s\n" "$value"'

storage-local-test:
    cabal test hanmoto-core:hanmoto-core-storage

publish-recovery-test:
    cabal test hanmoto-core:hanmoto-core-publish-recovery

storage-unkai-test:
    cabal test hanmoto-core:hanmoto-core-gcs

management-test:
    cabal test hanmoto-server:hanmoto-server-management

cli-publish-test: management-test
    python3 -B tests/acceptance/cli-config.py "$(cabal list-bin exe:hanmoto)"

cli-help-test:
    cabal build exe:hanmoto
    python3 -B tests/acceptance/cli-help.py "$(cabal list-bin exe:hanmoto)"

cli-assist-test:
    cabal build exe:hanmoto
    python3 -B tests/acceptance/cli-assist.py "$(cabal list-bin exe:hanmoto)"

# Plan 6 M1: project association, slug uniqueness, Mori outage and discussion lookup.
association-test:
    cabal test hanmoto-server:hanmoto-server-association

# Plan 6 M2: the indexer feed, resolver and Mori consumer fixture.
# Set HANMOTO_ACCEPT_FIXTURES=1 to rewrite tests/fixtures/mori-association-feed/v1.json.
mori-feed-test:
    cabal test hanmoto-server:hanmoto-server-mori-feed

# Plan 6 M3: the hanmoto.v1 facts over HTTP, and no outbox rows without a Kafka worker.
events-feed-test:
    cabal test hanmoto-server:hanmoto-server-events-feed

# Plan 6 M3: deliver hanmoto.v1 facts through the outbox worker to a Kafka-compatible
# broker. Defaults to the shared machine-wide Redpanda; each run uses its own topic prefix.
# Set HANMOTO_ACCEPT_FIXTURES=1 to rewrite tests/fixtures/hanmoto-v1/share-link-facts.json.
publication-events-test $HANMOTO_TEST_KAFKA_BROKERS="127.0.0.1:9092":
    cabal test hanmoto-server:hanmoto-server-publication-events

share-test:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    python3 -B tests/acceptance/standalone-management.py --shares

repository-publish-test:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    python3 -B tests/acceptance/repository-publish.py

# Enroll people and check their access on two deployments with real providers.
membership-test:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    python3 -B tests/acceptance/membership.py

# Run the person and administrator Hurl journeys plus the Chromium CORS check.
interface-test:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    export HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright/index.mjs"
    python3 -B tests/acceptance/interface-workflows.py

# Exercise browser sessions and publication links with real providers over HTTPS.
member-viewer-test:
    just member-browser-test viewer

member-native-test:
    just member-browser-test native

member-publish-test:
    just member-browser-test publish

member-share-test:
    just member-browser-test share

# Set HANMOTO_PREVIOUS_SERVER and HANMOTO_PREVIOUS_MIGRATE to the deployed source's binaries.
member-upgrade-test:
    just member-browser-test upgrade

member-browser-test journey:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    if [[ "${HANMOTO_BROWSER_ENGINE:-chromium}" == webkit ]]; then
      .dev/hanmoto-browser/node_modules/.bin/playwright install webkit
    else
      .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    fi
    export HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright/index.mjs"
    python3 -B tests/acceptance/member-workflows.py {{journey}}

gateway-test:
    cabal test hanmoto-server:hanmoto-server-gateway

browser-isolation-test:
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright/index.mjs" HANMOTO_BROWSER_ENTRY="$PWD/hanmoto-server/test/browser-isolation.mjs" cabal test hanmoto-server:hanmoto-server-gateway

# Verify member and guest artifact delivery against a disposable Kansoku account.
artifact-analytics-test:
    #!/usr/bin/env bash
    set -euo pipefail
    : "${KANSOKU_URL:?Set the disposable Kansoku HTTPS origin}"
    : "${KANSOKU_WRITE_KEY:?Set its ingest-only key}"
    : "${KANSOKU_SERVICE_TOKEN:?Set its metrics service token}"
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    export HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright/index.mjs"
    python3 -B tests/acceptance/artifact-analytics.py

# Render nagare/Config.hs with nagarectl 0.29.0 or later and validate the service and workers.
# Needs no Nagare context. Set NAGARECTL when nagarectl is not on PATH.
deployment-render-test:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-renderer
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    export HANMOTO_RENDERER="$(cabal list-bin exe:hanmoto-renderer)"
    python3 tests/deployment/render.py

boundary-test:
    cabal test hanmoto-server:hanmoto-server-boundary

api-perimeter-server $port="8080":
    cabal build exe:hanmoto-server exe:hanmoto-migrate
    bash tests/api/perimeter-server.sh "$(cabal list-bin exe:hanmoto-server)" "$(cabal list-bin exe:hanmoto-migrate)" "$port"

api-perimeter $port="8080":
    hurl-workbench --workspace hurl-workbench.dhall test suite perimeter --variables-file tests/api/vars.env --variable base_url="http://127.0.0.1:$port"

# Render the architecture page and exercise the capture boundaries.
renderer-test:
    #!/usr/bin/env bash
    set -euo pipefail
    export PLAYWRIGHT_BROWSERS_PATH="$PWD/.dev/hanmoto-browser/browsers"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    export HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright-core/index.mjs"
    export HANMOTO_CAPTURE_SCRIPT="$PWD/hanmoto-server/renderer/capture.mjs"
    cabal test hanmoto-server:hanmoto-server-renderer

# Publish a fixture and fetch its thumbnail using the real server, renderer and browser.
thumbnail-test:
    #!/usr/bin/env bash
    set -euo pipefail
    cabal build exe:hanmoto-server exe:hanmoto-gateway exe:hanmoto-renderer exe:hanmoto-migrate exe:hanmoto
    export HANMOTO_SERVER="$(cabal list-bin exe:hanmoto-server)"
    export HANMOTO_GATEWAY="$(cabal list-bin exe:hanmoto-gateway)"
    if [[ "$(uname -s)" == Darwin ]]; then
      cabal build test:hanmoto-server-renderer
      export HANMOTO_RENDERER="$(cabal list-bin test:hanmoto-server-renderer)"
      export HANMOTO_RENDERER_FIXTURE_MODE=1
    else
      export HANMOTO_RENDERER="$(cabal list-bin exe:hanmoto-renderer)"
    fi
    export HANMOTO_MIGRATE="$(cabal list-bin exe:hanmoto-migrate)"
    export HANMOTO_CLI="$(cabal list-bin exe:hanmoto)"
    export PLAYWRIGHT_BROWSERS_PATH="$PWD/.dev/hanmoto-browser/browsers"
    npm install --prefix .dev/hanmoto-browser --no-save --package-lock=false playwright@1.65.1
    .dev/hanmoto-browser/node_modules/.bin/playwright install --only-shell chromium
    export HANMOTO_PLAYWRIGHT_MODULE="$PWD/.dev/hanmoto-browser/node_modules/playwright-core/index.mjs"
    export HANMOTO_CAPTURE_SCRIPT="$PWD/hanmoto-server/renderer/capture.mjs"
    export HANMOTO_RENDERER_NODE="${HANMOTO_RENDERER_NODE:-$(command -v node)}"
    if [[ "$(uname -s)" == Linux ]]; then
      export HANMOTO_RENDERER_UNSHARE="${HANMOTO_RENDERER_UNSHARE:-$(command -v unshare)}"
      export HANMOTO_RENDERER_CHROMIUM="${HANMOTO_RENDERER_CHROMIUM:-$(node --input-type=module -e '
        const { chromium } = await import(process.env.HANMOTO_PLAYWRIGHT_MODULE);
        const { dirname, join } = await import("node:path");
        process.stdout.write(join(dirname(chromium.executablePath()), "../../" +
          chromium.executablePath().split("/").at(-3).replace("chromium-", "chromium_headless_shell-") +
          "/chrome-headless-shell-linux" + (process.arch === "arm64" ? "-arm64" : "64") + "/chrome-headless-shell"))
      ')}"
    fi
    python3 -B tests/acceptance/thumbnails.py

thumbnail-store-test:
    cabal test hanmoto-server:hanmoto-server-thumbnails
