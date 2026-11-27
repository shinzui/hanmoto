#!/usr/bin/env bash
set -euo pipefail

server=$1
migrate=$2
port=$3
scratch=$(mktemp -d /tmp/hanmoto-api.XXXXXX)
server_pid=
cleanup() {
    if [[ -n "$server_pid" ]]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
    fi
    pg_ctl -D "$scratch/pg" -m fast -w stop >/dev/null 2>&1 || true
    rm -r -- "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

initdb -D "$scratch/pg" -U hanmoto_test -A trust --no-locale -E UTF8 >/dev/null
pg_ctl -D "$scratch/pg" -l "$scratch/postgres.log" -o "-c listen_addresses='' -k '$scratch'" -w start >/dev/null
createdb -h "$scratch" -U hanmoto_test hanmoto
export DATABASE_URL="host=$scratch user=hanmoto_test dbname=hanmoto"
"$migrate" up

mkdir "$scratch/objects"
openssl rand -out "$scratch/signer" 32
chmod 600 "$scratch/signer"
export HTTP_HOST=127.0.0.1 HTTP_PORT="$port"
export HANMOTO_MANAGEMENT_ENABLED=true
export HANMOTO_MANAGEMENT_ALLOWED_ORIGINS="${HANMOTO_MANAGEMENT_ALLOWED_ORIGINS-https://ui.hanmoto.test}"
export HANMOTO_SHOMEI_URL=http://127.0.0.1:9 HANMOTO_EN_URL=http://127.0.0.1:9
export HANMOTO_SHOMEI_ISSUER=http://127.0.0.1:9 HANMOTO_SHOMEI_AUDIENCE=hanmoto-test HANMOTO_SHOMEI_AGENT_SCOPE=publication:write
export HANMOTO_SHOMEI_CLIENT_ID=fixture HANMOTO_SHOMEI_CLIENT_SECRET=fixture HANMOTO_EN_KEY=fixture
export HANMOTO_STORAGE_BACKEND=filesystem HANMOTO_STORAGE_ROOT="$scratch/objects"
export HANMOTO_VIEWER_BASE="http://127.0.0.1:$port" HANMOTO_CONTENT_DOMAIN=publication-content.test
export HANMOTO_VIEW_SIGNING_KEY_ID=fixture HANMOTO_VIEW_SIGNING_KEY_FILE="$scratch/signer"

"$server" &
server_pid=$!
printf '%s\n' "$server_pid" > "$scratch/server.pid"
printf 'Hanmoto server PID file is %s/server.pid\n' "$scratch"
wait "$server_pid"
