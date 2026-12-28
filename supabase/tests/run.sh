#!/usr/bin/env bash
# Applies every migration to a throwaway database with scripts/apply-migrations.sh,
# the way a deploy does, and runs the SQL tests.
#
#   supabase/tests/run.sh                 starts a temporary Postgres 16
#   PGHOST=... PGUSER=... PGPASSWORD=... supabase/tests/run.sh
#                                         uses that server (CI does this)
#
# PGUSER must be a superuser not named "postgres": on Supabase `postgres` is an
# ordinary role, and the tests recreate that. Never point this at a real project.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIGRATIONS="$HERE/../migrations"
DB="lastlogged_test_$$"
# The first migration after which old data has to be repaired.
UPGRADE_FROM="20261222000001"

export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"
TMP=""
SERVER_USER=""
OLDER="$(mktemp -d)"

as_server_user() {
  if [ -n "$SERVER_USER" ]; then runuser -u "$SERVER_USER" -- "$@"; else "$@"; fi
}

cleanup() {
  local status=$?
  rm -rf "$OLDER"
  if [ -n "$TMP" ]; then
    as_server_user "$BIN/pg_ctl" -D "$TMP/data" -m immediate -w stop >/dev/null 2>&1 || true
    rm -rf "$TMP"
  else
    psql -X -q -d postgres -c "DROP DATABASE IF EXISTS $DB WITH (FORCE)" >/dev/null 2>&1 || true
  fi
  exit "$status"
}
trap cleanup EXIT

if [ -z "${PGHOST:-}" ]; then
  BIN="${PG_BIN:-}"
  [ -n "$BIN" ] || BIN="$(ls -d /usr/lib/postgresql/*/bin /opt/homebrew/opt/postgresql@16/bin 2>/dev/null | sort -V | tail -1 || true)"
  [ -n "$BIN" ] || BIN="$(dirname "$(command -v initdb || echo /missing/initdb)")"
  if [ ! -x "$BIN/initdb" ]; then
    echo "Postgres server binaries not found. Install Postgres 16, set PG_BIN, or set PGHOST and PGUSER." >&2
    exit 1
  fi
  export PATH="$BIN:$PATH"
  # initdb refuses to run as root.
  if [ "$(id -u)" = "0" ]; then SERVER_USER="${PG_SERVER_USER:-postgres}"; fi
  # /tmp keeps the socket path under the 107-byte limit.
  TMP="$(mktemp -d /tmp/llpg.XXXXXX)"
  if [ -n "$SERVER_USER" ]; then chown "$SERVER_USER" "$TMP"; fi
  as_server_user "$BIN/initdb" -D "$TMP/data" -U supabase_admin -A trust -E UTF8 --no-locale >"$TMP/initdb.log" 2>&1 \
    || { cat "$TMP/initdb.log" >&2; exit 1; }
  as_server_user "$BIN/pg_ctl" -D "$TMP/data" -l "$TMP/server.log" -w \
    -o "-c listen_addresses='' -k $TMP -c fsync=off" start >/dev/null \
    || { cat "$TMP/server.log" >&2; exit 1; }
  export PGHOST="$TMP" PGUSER=supabase_admin
  psql -X -q -d template1 -c "CREATE DATABASE postgres" 2>/dev/null || true
fi

run() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" "$@"; }

# As the non-superuser that owns the schema on Supabase.
migrate() {
  PGDATABASE="$DB" PGOPTIONS="${PGOPTIONS} -c role=postgres" "$HERE/../../scripts/apply-migrations.sh" "$@"
}

# Prints the last line of a command's output, or all of it when it fails.
summary() {
  local out
  out="$("$@" 2>&1)" || { printf '%s\n' "$out" >&2; return 1; }
  printf '%s\n' "$out" | tail -1
}

"$HERE/setup/create-db.sh" "$DB"

# An upgrade: the older migrations, rows as they could be under the old rules,
# then the rest. The runner has to apply only the new files.
for file in "$MIGRATIONS"/*.sql; do
  version="$(basename "$file" | cut -d_ -f1)"
  if [[ "$version" < "$UPGRADE_FROM" ]]; then cp "$file" "$OLDER/"; fi
done
MIGRATIONS_DIR="$OLDER" migrate >/dev/null
run -f "$HERE/fixtures/legacy.sql"
summary migrate

# A second run finds nothing to do.
again="$(migrate)"
if [[ "$again" != "Applied 0 migrations"* ]]; then
  echo "A second run was not a no-op:" >&2
  echo "$again" >&2
  exit 1
fi

# Every file claims to be safe to run again. Hold them to it: once for real,
# committed, then each in a rolled-back transaction compared before and after.
for file in "$MIGRATIONS"/*.sql; do
  run -1 -c "SET ROLE postgres" -f "$file" >/dev/null \
    || { echo "FAILED to re-run: $(basename "$file")" >&2; exit 1; }
done
summary migrate --verify-idempotent

run -f "$HERE/setup/helpers.sql"

failed=0
for test in "$HERE"/*.test.sql; do
  # One transaction per file, rolled back, so files cannot affect each other.
  if output="$(PGOPTIONS="${PGOPTIONS} -c client_min_messages=notice" \
      run -c "BEGIN" -f "$test" -c "ROLLBACK" 2>&1 >/dev/null)"; then
    echo "PASS $(basename "$test") ($(grep -c 'ok: ' <<<"$output" || true) assertions)"
  else
    echo "FAIL $(basename "$test")"
    grep -v 'ok: ' <<<"$output" | sed 's/^/     /'
    failed=1
  fi
done
"$HERE/concurrency.sh" "$DB" || failed=1
exit "$failed"
