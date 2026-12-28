#!/usr/bin/env bash
# migrate-push.sh [DATABASE_URL | ENV_FILE]: pushes the migrations this
# database doesn't have yet. Shows where it is connected and what is pending
# (a dry run), applies only that with scripts/apply-migrations.sh, and then
# runs the access checks from DEPLOYMENT.md.
#
#   scripts/migrate-push.sh 'postgresql://postgres:...@db.example.com:5432/postgres'
#   scripts/migrate-push.sh ~/.config/lastlogged/production.env   # a DATABASE_URL= line
#   DATABASE_URL=... scripts/migrate-push.sh
#
# Without an argument it uses DATABASE_URL, or the PG* variables. Take a backup
# first (DEPLOYMENT.md, "Database backup").
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ $# -gt 1 ]; then
  echo "Usage: $0 [DATABASE_URL | ENV_FILE]" >&2
  exit 2
fi
case "${1:-}" in
  "") ;;
  postgres://* | postgresql://*) export DATABASE_URL="$1" ;;
  *)
    [ -f "$1" ] || { echo "$1 is neither a postgres:// URL nor a file." >&2; exit 2; }
    # Read the one line; the file is not executed.
    url="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\{1,\}\)\{0,1\}DATABASE_URL=//p' "$1" | tail -1)"
    url="${url%\"}"; url="${url#\"}"; url="${url%\'}"; url="${url#\'}"
    [ -n "$url" ] || { echo "$1 has no DATABASE_URL= line." >&2; exit 2; }
    export DATABASE_URL="$url"
    ;;
esac

if [ -n "${DATABASE_URL:-}" ]; then
  PSQL=(psql "$DATABASE_URL" -X -q -At -v ON_ERROR_STOP=1)
else
  PSQL=(psql -X -q -At -v ON_ERROR_STOP=1)
fi
echo "Database: $("${PSQL[@]}" -c "SELECT current_user || ' on ' || current_database() || ' at ' || COALESCE(inet_server_addr()::TEXT, 'the local socket') || ', ' || split_part(version(), ' ', 2)")"
echo

plan="$("$here/apply-migrations.sh" --dry-run)"
echo "$plan"
if [[ "$plan" != "Applied 0 migrations"* ]]; then
  echo
  "$here/apply-migrations.sh"
fi

# What DEPLOYMENT.md asks to check after every push.
open="$("${PSQL[@]}" -c "
  SELECT 'table without row level security: ' || relname FROM pg_class
  WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' AND NOT relrowsecurity
  UNION ALL
  SELECT 'security definer function without a fixed search_path: ' || proname FROM pg_proc
  WHERE pronamespace = 'public'::regnamespace AND prosecdef
    AND NOT COALESCE(array_to_string(proconfig, ',') LIKE '%search_path=%', false)")"
if [ -n "$open" ]; then
  echo
  echo "These are open to the public API. Close them with a new migration:" >&2
  while IFS= read -r line; do echo "  $line" >&2; done <<<"$open"
  exit 1
fi
echo "Access checks passed: every public table has RLS, every SECURITY DEFINER function a search_path."
