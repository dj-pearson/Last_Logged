#!/usr/bin/env bash
# test-edge-image.sh COMMAND...
# Starts the edge service with a throwaway configuration and checks that it
# answers, reports its version, refuses unauthenticated calls and stops cleanly.
# "{}" in COMMAND becomes the path of a KEY=value file with the configuration.
# Without a container: test-edge-image.sh node --env-file={} edge-functions/dist/index.js
set -euo pipefail

work="$(mktemp -d)"
pid=""
cleanup() { if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi; rm -rf "$work"; }
trap cleanup EXIT

port="${PORT:-3199}"
key="$(openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 2>/dev/null | base64 | tr -d '\n')"
cat > "$work/env" <<EOF
PORT=$port
APP_VERSION=image-test
SUPABASE_URL=http://127.0.0.1:9
SUPABASE_SERVICE_ROLE_KEY=test
REVENUECAT_WEBHOOK_AUTH=test-webhook
CRON_SECRET=test-cron
APNS_KEY_ID=TESTKEY123
APNS_TEAM_ID=TESTTEAM12
APNS_KEY_CONTENT=$key
APNS_PRODUCTION=false
RATE_LIMIT_STORE=memory
EOF

"${@//\{\}/$work/env}" > "$work/log" 2>&1 &
pid=$!

base="http://127.0.0.1:$port"
fail() { echo "::error::$1"; cat "$work/log"; exit 1; }
status() { curl -s -o "$work/body" -w '%{http_code}' --max-time 10 "$@"; }
expect() { # expect CODE NAME curl-arguments...
  local got
  got="$(status "${@:3}")" || true
  [[ "$got" == "$1" ]] || fail "$2: expected $1, got $got"
  echo "ok: $2"
}

for _ in $(seq 30); do
  kill -0 "$pid" 2>/dev/null || fail "the service exited while starting"
  [[ "$(status "$base/health/live" || true)" == 200 ]] && break
  sleep 1
done
expect 200 "liveness" "$base/health/live"
expect 503 "health reports an unreachable database" "$base/health"
[[ "$(cat "$work/body")" == *image-test* ]] || fail "/health does not report APP_VERSION"
echo "ok: version"
expect 401 "digest needs the cron secret" -X POST "$base/send-reminder-digest"
expect 401 "webhook needs its header" -X POST "$base/webhooks/revenuecat" -d '{}'

kill -TERM "$pid"
code=0
wait "$pid" || code=$?
pid=""
[[ "$code" == 0 ]] || fail "SIGTERM: expected a clean exit, got status $code"
echo "ok: clean shutdown"
