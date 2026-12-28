#!/usr/bin/env bash
# apply-migrations.sh: applies supabase/migrations in name order and records
# each file, with its SHA-256, in the ledger table public.schema_migrations.
#
#   scripts/apply-migrations.sh                       apply what the ledger doesn't have
#   scripts/apply-migrations.sh --dry-run             list it, change nothing
#   scripts/apply-migrations.sh --status              every file: applied, pending or changed
#   scripts/apply-migrations.sh --baseline            record every pending file as applied
#                                                     WITHOUT running it, for a database
#                                                     built before this runner existed
#   scripts/apply-migrations.sh --verify-idempotent   re-run every applied file, each in a
#                                                     transaction that is rolled back, and
#                                                     fail if one errors or changes anything
#
# Connection: DATABASE_URL if set, otherwise the PG* variables (PGHOST, PGPORT,
# PGUSER, PGPASSWORD, PGDATABASE). Connect as the role that owns the schema
# (`postgres` on Supabase), not as a superuser, or the objects get the wrong owner.
# The database must already have Supabase's auth schema (auth.users, auth.uid());
# CI loads supabase/tests/setup/supabase_stub.sql for that.
#
# Each file runs in its own transaction together with its ledger row, so a file
# is either applied and recorded or neither. The first failure stops the run.
# A file whose checksum differs from the ledger stops every mode but --status.
# A session advisory lock keeps two runs from interleaving.
#
# MIGRATIONS_DIR overrides the directory (the SQL tests use it).
# --verify-idempotent takes the same locks as the migrations: scratch databases only.
set -euo pipefail

usage() {
  echo "Usage: $0 [--dry-run | --status | --baseline | --verify-idempotent]" >&2
  exit 2
}
mode="apply"
case "${1:-}" in
  "") ;;
  --dry-run) mode="dry-run" ;;
  --status) mode="status" ;;
  --baseline) mode="baseline" ;;
  --verify-idempotent) mode="verify" ;;
  *) usage ;;
esac
[ $# -le 1 ] || usage

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="${MIGRATIONS_DIR:-$here/../supabase/migrations}"
dir="$(cd "$dir" && pwd)"
ledger="public.schema_migrations"
lock="pg_advisory_lock(hashtext('public.schema_migrations'))"

die() { echo "$*" >&2; exit 1; }
command -v psql >/dev/null || die "psql not found. Install the PostgreSQL client."

if [ -n "${DATABASE_URL:-}" ]; then
  PSQL=(psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1)
else
  PSQL=(psql -X -q -v ON_ERROR_STOP=1)
fi
# "already exists, skipping" is the expected answer to a guarded statement.
export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"
export PGAPPNAME="${PGAPPNAME:-apply-migrations}"
q() { "${PSQL[@]}" -At -c "$1"; }

checksum() {
  # sha256sum on Linux, shasum on macOS.
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# ---------------------------------------------------------------------------
# Files and ledger
# ---------------------------------------------------------------------------
shopt -s nullglob
files=("$dir"/*.sql)
shopt -u nullglob
[ ${#files[@]} -gt 0 ] || die "No migrations in $dir"
case "$dir" in *"'"*) die "The migrations path can't contain a quote: $dir" ;; esac
for file in "${files[@]}"; do
  name="$(basename "$file")"
  [[ "$name" =~ ^[0-9]{14}_[a-z0-9_]+\.sql$ ]] \
    || die "$name: migration names are <14-digit timestamp>_<lowercase words>.sql"
  # The runner owns the transaction; a file that ends it would commit half of itself.
  if grep -Eiq '^[[:space:]]*(BEGIN([[:space:]]+(WORK|TRANSACTION))?|START[[:space:]]+TRANSACTION|COMMIT|ROLLBACK|END[[:space:]]+(WORK|TRANSACTION))[[:space:]]*;' "$file"; then
    die "$name: has its own BEGIN, COMMIT or ROLLBACK. The runner wraps each file in a transaction; remove them."
  fi
done

# filename<TAB>checksum<TAB>applied_at<TAB>applied_by, one line per recorded file.
: > "$work/ledger"
if [ "$(q "SELECT to_regclass('$ledger') IS NOT NULL")" = "t" ]; then
  "${PSQL[@]}" -At -F "$(printf '\t')" \
    -c "SELECT filename, checksum, to_char(applied_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI'), applied_by FROM $ledger ORDER BY filename" \
    > "$work/ledger"
fi
recorded() { awk -F'\t' -v f="$1" '$1 == f { print $2 }' "$work/ledger"; }

pending=()
changed=()
for file in "${files[@]}"; do
  name="$(basename "$file")"
  sum="$(recorded "$name")"
  if [ -z "$sum" ]; then
    pending+=("$file")
  elif [ "$sum" != "$(checksum "$file")" ]; then
    changed+=("$name")
  fi
done
missing="$(awk -F'\t' '{ print $1 }' "$work/ledger" | while read -r name; do
  [ -f "$dir/$name" ] || echo "$name"
done)"

if [ "$mode" = "status" ]; then
  for file in "${files[@]}"; do
    name="$(basename "$file")"
    sum="$(recorded "$name")"
    if [ -z "$sum" ]; then
      printf '%-10s %s\n' "pending" "$name"
    elif [ "$sum" != "$(checksum "$file")" ]; then
      printf '%-10s %s (edited after it was applied)\n' "CHANGED" "$name"
    else
      printf '%-10s %s  %s by %s\n' "applied" "$name" \
        "$(awk -F'\t' -v f="$name" '$1 == f { print $3 }' "$work/ledger")" \
        "$(awk -F'\t' -v f="$name" '$1 == f { print $4 }' "$work/ledger")"
    fi
  done
  for name in $missing; do printf '%-10s %s (recorded, but not in %s)\n' "unknown" "$name" "$dir"; done
  echo "${#files[@]} files: $((${#files[@]} - ${#pending[@]} - ${#changed[@]})) applied, ${#pending[@]} pending, ${#changed[@]} changed."
  exit 0
fi

# An applied file that has since changed means the repository and the database
# disagree about the schema. Applying later files on top of that is a guess.
if [ ${#changed[@]} -gt 0 ]; then
  {
    echo "These migrations were applied, and their files have changed since:"
    printf '  %s\n' "${changed[@]}"
    echo
    echo "Don't edit an applied migration; add a new one. If the edit really changes nothing"
    echo "(a comment), record the new checksum on purpose:"
    echo "  UPDATE $ledger SET checksum = '<sha256 of the file>' WHERE filename = '<name>';"
  } >&2
  exit 1
fi
for name in $missing; do
  echo "Note: $name is in the ledger but not in $dir (a newer branch applied it?)." >&2
done

# ---------------------------------------------------------------------------
# --verify-idempotent
# ---------------------------------------------------------------------------
if [ "$mode" = "verify" ]; then
  [ ${#pending[@]} -eq 0 ] || die "${#pending[@]} migration(s) pending. Apply them first; this re-runs applied files."
  failed=0
  for file in "${files[@]}"; do
    name="$(basename "$file")"
    cat > "$work/verify.sql" <<SQL
SELECT $lock AS locked \gset
\i '$here/schema-fingerprint.sql'
BEGIN;
CREATE TEMP TABLE fp_before ON COMMIT DROP AS SELECT line FROM pg_temp.schema_fingerprint() AS line;
\i '$file'
CREATE TEMP TABLE fp_after ON COMMIT DROP AS SELECT line FROM pg_temp.schema_fingerprint() AS line;
SELECT '@@ - ' || line FROM (SELECT line FROM fp_before EXCEPT ALL SELECT line FROM fp_after) gone
UNION ALL
SELECT '@@ + ' || line FROM (SELECT line FROM fp_after EXCEPT ALL SELECT line FROM fp_before) came
ORDER BY 1;
ROLLBACK;
SQL
    if "${PSQL[@]}" -At -f "$work/verify.sql" > "$work/out" 2>&1; then
      if grep -q '^@@ ' "$work/out"; then
        echo "CHANGED  $name"
        grep '^@@ ' "$work/out" | sed 's/^@@ /         /'
        failed=1
      else
        echo "ok       $name"
      fi
    else
      echo "FAILED   $name"
      grep -v '^@@ ' "$work/out" | sed 's/^/         /'
      failed=1
    fi
  done
  if [ "$failed" -ne 0 ]; then
    echo "Some migrations can't be re-run safely." >&2
    exit 1
  fi
  echo "Re-ran ${#files[@]} migrations: none failed, none changed the schema or the data."
  exit 0
fi

# ---------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------
if [ ${#pending[@]} -eq 0 ]; then
  echo "Applied 0 migrations: the database is up to date (${#files[@]} recorded)."
  exit 0
fi

newest="$(awk -F'\t' '{ print $1 }' "$work/ledger" | tail -1)"
echo "Pending (${#pending[@]}):"
for file in "${pending[@]}"; do
  name="$(basename "$file")"
  if [ -n "$newest" ] && [[ "$name" < "$newest" ]]; then
    echo "  $name  (older than $newest, which is applied: merged late?)"
  else
    echo "  $name"
  fi
done

if [ "$mode" = "dry-run" ]; then
  echo "Dry run: nothing applied."
  exit 0
fi

if [ "$mode" = "apply" ] \
  && [ "$(q "SELECT to_regclass('auth.users') IS NOT NULL AND to_regprocedure('auth.uid()') IS NOT NULL")" != "t" ]; then
  die "This database has no auth.users or auth.uid(). Run against a Supabase database, or load supabase/tests/setup/supabase_stub.sql first (CI does)."
fi

# ---------------------------------------------------------------------------
# Apply or baseline, in one session that holds the lock
# ---------------------------------------------------------------------------
names_sql="$(for file in "${pending[@]}"; do printf "'%s'," "$(basename "$file")"; done)"
names_sql="${names_sql%,}"
{
  cat <<SQL
SET lock_timeout = '${MIGRATE_LOCK_TIMEOUT:-10min}';
SELECT $lock AS locked \gset
RESET lock_timeout;

DO \$\$
DECLARE
    v_role TEXT;
BEGIN
    -- Created once, by the first run; later runs may connect as another role.
    IF to_regclass('$ledger') IS NULL THEN
        CREATE TABLE $ledger (
            filename    TEXT PRIMARY KEY,
            checksum    TEXT NOT NULL,
            applied_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
            applied_by  TEXT NOT NULL DEFAULT current_user
        );
        COMMENT ON TABLE $ledger IS 'Applied migration ledger, maintained by scripts/apply-migrations.sh.';
        -- Not for the public API: RLS with no policies, and no grants to the API roles.
        ALTER TABLE $ledger ENABLE ROW LEVEL SECURITY;
        REVOKE ALL ON $ledger FROM PUBLIC;
        FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
            IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role) THEN
                EXECUTE format('REVOKE ALL ON $ledger FROM %I', v_role);
            END IF;
        END LOOP;
    END IF;
    -- Another run may have finished while this one waited for the lock.
    IF EXISTS (SELECT 1 FROM $ledger WHERE filename IN ($names_sql)) THEN
        RAISE EXCEPTION 'Another run recorded some of these migrations while this one waited. Run it again.';
    END IF;
END;
\$\$;
SQL
  if [ "$mode" = "baseline" ]; then
    echo "BEGIN;"
    for file in "${pending[@]}"; do
      echo "INSERT INTO $ledger (filename, checksum) VALUES ('$(basename "$file")', '$(checksum "$file")');"
    done
    echo "COMMIT;"
  else
    for file in "${pending[@]}"; do
      name="$(basename "$file")"
      cat <<SQL
\echo -n 'applying $name ... '
BEGIN;
\i '$file'
INSERT INTO $ledger (filename, checksum) VALUES ('$name', '$(checksum "$file")');
COMMIT;
\echo ok
-- A SET in one file must not carry into the next.
RESET ALL;
SQL
    done
    # A running PostgREST caches the schema; tell it to read it again.
    echo "NOTIFY pgrst, 'reload schema';"
  fi
} > "$work/run.sql"

if [ "$mode" = "baseline" ]; then
  "${PSQL[@]}" -f "$work/run.sql"
  echo "Baselined ${#pending[@]} migration(s): recorded as applied, not run."
  exit 0
fi

echo
set +e
"${PSQL[@]}" -f "$work/run.sql" | tee "$work/out"
status="${PIPESTATUS[0]}"
set -e
done_count="$(grep -c ' ok$' "$work/out" || true)"
if [ "$status" -ne 0 ]; then
  echo
  if [ "$done_count" -lt ${#pending[@]} ] && grep -q '^applying ' "$work/out"; then
    echo "FAILED: $(basename "${pending[$done_count]}") was rolled back and not recorded." >&2
  else
    echo "FAILED before any migration ran (connection, lock or ledger)." >&2
  fi
  echo "$done_count migration(s) before it were applied and recorded. Fix it and run again." >&2
  exit 1
fi
echo "Applied $done_count migration(s)."
