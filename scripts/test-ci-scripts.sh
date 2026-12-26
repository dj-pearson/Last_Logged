#!/usr/bin/env bash
# Tests for the helper scripts the deploy workflows run.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
here="$PWD/scripts"
failures=0
work="$(mktemp -d)"
server_pid=""
cleanup() { [ -z "$server_pid" ] || kill "$server_pid" 2>/dev/null; rm -rf "$work"; }
trap cleanup EXIT

# expect NAME WANTED_EXIT WANTED_TEXT command...
expect() {
  local name="$1" want="$2" text="$3" out code
  shift 3
  out="$("$@" 2>&1)" && code=0 || code=$?
  if [ "$code" -eq "$want" ] && [[ "$out" == *"$text"* ]]; then
    echo "ok   $name"
  else
    echo "FAIL $name (exit $code, wanted $want and '$text')"
    printf '%s\n' "$out" | sed 's/^/     /'
    failures=$((failures + 1))
  fi
}

# params KEY=VALUE... : run release-params.sh with a clean environment
params() { env -i PATH="$PATH" HOME="$HOME" GITHUB_REF=refs/heads/main GITHUB_RUN_NUMBER=42 "$@" "$here/release-params.sh"; }

# A scratch repository gives the auto-increment something to read.
git init -q "$work/repo"
git -C "$work/repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m x
in_repo() { (cd "$work/repo" && "$@"); }

expect "no tags gives 1.0.0" 0 "version=1.0.0" in_repo params
for t in v1.2.9 v1.2.10 v2.0.0-beta.1 vnext; do git -C "$work/repo" tag "$t"; done
expect "next patch, ignoring odd tags" 0 "version=1.2.11" in_repo params
expect "run number is the version code" 0 "code=42" params INPUT_VERSION=1.2.3
expect "tag sets the version" 0 "version=3.4.5" params GITHUB_REF=refs/tags/v3.4.5
expect "tag goes to internal" 0 "track=internal" params GITHUB_REF=refs/tags/v3.4.5
expect "tag is not a dry run" 0 "dry_run=false" params GITHUB_REF=refs/tags/v3.4.5
expect "bad tag is refused" 1 "Version must" params GITHUB_REF=refs/tags/vnext
# shellcheck disable=SC2016 # the payloads must stay literal
expect "injection in version is refused" 1 "Version must" params 'INPUT_VERSION=1.0.0"; touch pwned; "'
# shellcheck disable=SC2016
expect "injection in code is refused" 1 "versionCode must" params INPUT_VERSION=1.0.0 'INPUT_VERSION_CODE=$(touch pwned)'
expect "newline in version is refused" 1 "Version must" params "INPUT_VERSION=1.0.0
track=production"
expect "code above the Play limit is refused" 1 "versionCode must" params INPUT_VERSION=1.0.0 INPUT_VERSION_CODE=2100000001
expect "unknown track is refused" 1 "Unknown track" params INPUT_VERSION=1.0.0 INPUT_TRACK=everyone
expect "production is staged by default" 0 "user_fraction=0.1" params INPUT_VERSION=1.0.0 INPUT_TRACK=production
expect "staged status" 0 "status=inProgress" params INPUT_VERSION=1.0.0 INPUT_TRACK=production INPUT_USER_FRACTION=0.25
expect "full rollout is completed" 0 "status=completed" params INPUT_VERSION=1.0.0 INPUT_TRACK=production INPUT_USER_FRACTION=1.0
expect "production has its own environment" 0 "environment=play-production" params INPUT_VERSION=1.0.0 INPUT_TRACK=production
for f in 0 0.0 1.5 -0.1 abc; do
  expect "fraction $f is refused" 1 "user_fraction must" params INPUT_VERSION=1.0.0 INPUT_TRACK=production INPUT_USER_FRACTION=$f
done
expect "dry run never uses the production environment" 0 "environment=play-dry-run" \
  params INPUT_VERSION=1.0.0 INPUT_TRACK=production INPUT_DRY_RUN=true

expect "missing value fails" 1 "Not set: B" env A=x B= "$here/require-env.sh" A B
expect "missing value only warns in a dry run" 0 "Not set: B" env DRY_RUN=true A=x "$here/require-env.sh" A B
expect "plain http is refused" 1 "https" env API_URL=http://x "$here/require-env.sh" API_URL
expect "values are never printed" 1 "Not set: B." env A=topsecret "$here/require-env.sh" A B
if [[ "$(env A=topsecret "$here/require-env.sh" A B 2>&1)" == *topsecret* ]]; then echo "FAIL value leaked"; failures=$((failures + 1)); fi

# A tiny /health server that reports the old version twice, then the new one.
cat > "$work/health.py" <<'PY'
import http.server, json, sys
hits = 0
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        global hits
        hits += 1
        body = json.dumps({"version": "0" * 40 if hits <= 2 else "abcdef1234567890"}).encode()
        self.send_response(200 if self.path == "/health" else 404)
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_port))
s.serve_forever()
PY
python3 "$work/health.py" "$work/port" &
server_pid=$!
for _ in $(seq 50); do [ -s "$work/port" ] && break; sleep 0.1; done
base="http://127.0.0.1:$(cat "$work/port")"
expect "waits for the new version" 0 "Live: version" env POLL_INTERVAL=0 "$here/wait-for-version.sh" "$base/" abcdef1234567890 1000
expect "accepts a short commit hash" 0 "Live: version" env POLL_INTERVAL=0 "$here/wait-for-version.sh" "$base" abcdef1234567890ffff 1000
expect "gives up on the wrong version" 1 "did not report" env POLL_INTERVAL=1 "$here/wait-for-version.sh" "$base" 9999999999 1
expect "gives up when nothing answers" 1 "HTTP 000" env POLL_INTERVAL=1 "$here/wait-for-version.sh" http://127.0.0.1:1 9999999999 1

if [ "$failures" -gt 0 ]; then echo "$failures failed"; exit 1; fi
echo "All script tests passed."
