#!/usr/bin/env bash
# wait-for-version.sh BASE_URL VERSION TIMEOUT_SECONDS
# Polls BASE_URL/health until it answers 200 with that version. A short commit
# hash of seven or more characters counts as a match. Exits 1 on timeout.
set -euo pipefail

base="${1:?base URL}"
want="${2:?version}"
timeout="${3:?timeout in seconds}"
interval="${POLL_INTERVAL:-10}"
deadline=$((SECONDS + timeout))
last="no answer"

while :; do
  body="$(mktemp)"
  code="$(curl --silent --max-time 10 --output "$body" --write-out '%{http_code}' "${base%/}/health" || true)"
  got="$(python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("version") or "")
except Exception: print("")' "$body")"
  rm -f "$body"
  if [ "$code" = 200 ] && [ "${#got}" -ge 7 ] && [[ "$want" == "$got"* ]]; then
    echo "Live: version $got"
    exit 0
  fi
  last="HTTP ${code:-000}, version '${got}'"
  echo "Waiting for $want ($last)"
  [ $((SECONDS + interval)) -lt "$deadline" ] || break
  sleep "$interval"
done

echo "::error::The service did not report $want within ${timeout}s. Last answer: $last."
case "$last" in
  *"'dev'" | *"''") echo "::error::Set APP_VERSION in Coolify to the deployed commit (see DEPLOYMENT.md, 'Edge service')." ;;
esac
exit 1
