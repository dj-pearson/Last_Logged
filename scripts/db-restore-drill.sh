#!/usr/bin/env bash
# db-restore-drill.sh DUMP_FILE
# Proves a backup can be restored: loads it into a new, throwaway database on
# the server in DRILL_DATABASE_URL, checks it, and drops that database again.
# Point it at a scratch Postgres, never at production.
set -euo pipefail

: "${DRILL_DATABASE_URL:?Set DRILL_DATABASE_URL to the postgres database of a scratch server, as a superuser}"
dump="$(realpath "${1:?Usage: db-restore-drill.sh DUMP_FILE}")"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
db="lastlogged_drill_$(date -u +%s)_$$"
work="$(mktemp -d)"
admin() { psql "$DRILL_DATABASE_URL" -XqAt -v ON_ERROR_STOP=1 "$@"; }
cleanup() { admin -c "drop database if exists $db with (force)" || true; rm -rf "$work"; }
trap cleanup EXIT

(cd "$(dirname "$dump")" && sha256sum --check --quiet "$(basename "$dump").sha256")

started=$SECONDS
admin -c "create database $db"
# Same server, credentials and options, different database.
target="$(python3 -c 'import sys
from urllib.parse import urlsplit, urlunsplit
u = urlsplit(sys.argv[1]); print(urlunsplit(u._replace(path="/" + sys.argv[2])))' "$DRILL_DATABASE_URL" "$db")"
in_db() { psql "$target" -XqAt -v ON_ERROR_STOP=1 "$@"; }

# What a Supabase server has before the application schema arrives.
# uuid-ossp lives in "extensions" on Supabase, in "public" elsewhere.
ext_schema=extensions
if [[ "$(pg_restore --schema-only --file=- "$dump")" == *"public.uuid_generate_v4()"* ]]; then ext_schema=public; fi
in_db -v ext="$ext_schema" <<'SQL'
do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if not exists (select from pg_roles where rolname = r) then
      execute format('create role %I nologin', r);
    end if;
  end loop;
end $$;
create schema extensions;
create extension "uuid-ossp" schema :"ext";
create extension pgcrypto schema :"ext";
SQL
# A real Supabase dump also mentions roles this scratch server doesn't have.
# Grants to them are left out; anything else that fails stops the drill.
pg_restore --list "$dump" | grep -vE ' (ACL|DEFAULT ACL|EXTENSION|COMMENT - EXTENSION|SCHEMA - public|COMMENT - SCHEMA public) ' > "$work/list"
pg_restore --dbname="$target" --no-owner --no-privileges --exit-on-error --use-list="$work/list" "$dump"
echo "Restored in $((SECONDS - started))s."

in_db -f "$here/db-row-counts.sql" > "$work/counts"
if [ -f "$dump.counts" ]; then
  # Rows written between the dump and the count make small differences on a
  # busy server; look at them rather than ignoring them.
  diff "$dump.counts" "$work/counts" || { echo "Row counts differ from the source (< source, > restored)."; exit 1; }
fi
orphans="$(in_db -c 'select count(*) from public.users u left join auth.users a on a.id = u.auth_id where a.id is null')"
[ "$orphans" = 0 ] || { echo "$orphans profiles have no auth user"; exit 1; }
unprotected="$(in_db -c "select string_agg(relname, ', ') from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity")"
[ -z "$unprotected" ] || { echo "Row level security is off on: $unprotected"; exit 1; }
cat "$work/counts"
echo "Backup is restorable."
