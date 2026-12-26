#!/usr/bin/env bash
# container-smoke.sh IMAGE
# Starts the image with fake settings and checks what only the image can get
# wrong: the user, the health check, the files in it and the stop signal.
set -euo pipefail
image="${1:?image}"
name="lastlogged-edge-smoke-$$"
trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
fail() { echo "FAIL: $1"; docker logs "$name" 2>&1 | tail -20; exit 1; }

key="$(openssl ecparam -name prime256v1 -genkey -noout | openssl pkcs8 -topk8 -nocrypt | base64 | tr -d '\n')"
docker run -d --name "$name" --health-interval 1s --health-start-period 1s \
  -e SUPABASE_URL=http://127.0.0.1:1 -e SUPABASE_SERVICE_ROLE_KEY=fake -e REVENUECAT_WEBHOOK_AUTH=fake \
  -e APNS_KEY_ID=FAKE -e APNS_TEAM_ID=FAKE -e APNS_PRODUCTION=false -e APNS_KEY_CONTENT="$key" \
  "$image" >/dev/null

for _ in $(seq 1 30); do
  health="$(docker inspect -f '{{.State.Health.Status}}' "$name")"
  [ "$health" = healthy ] && break
  sleep 1
done
[ "$health" = healthy ] || fail "health status is $health"
[ "$(docker exec "$name" id -u)" != 0 ] || fail "runs as root"
[ "$(docker exec "$name" ls /app | sort | tr '\n' ' ')" = "dist node_modules package.json " ] || fail "unexpected files in /app"

docker stop --time 10 "$name" >/dev/null
code="$(docker inspect -f '{{.State.ExitCode}}' "$name")"
[ "$code" = 0 ] || fail "exit code $code after SIGTERM"
echo "PASS: healthy, not root, exits 0 on SIGTERM"
