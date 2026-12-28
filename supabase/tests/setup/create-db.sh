#!/usr/bin/env bash
# create-db.sh NAME: creates an empty database with what Supabase would have
# put there before the migrations run (supabase_stub.sql: the API roles, the
# auth schema, auth.users, auth.uid()) and Supabase's search_path. Connects
# with the PG* variables as a superuser that is not "postgres". Test servers only.
set -euo pipefail
db="${1:?Usage: create-db.sh NAME}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"
admin() { psql -X -q -v ON_ERROR_STOP=1 "$@"; }

admin -d postgres -c "CREATE DATABASE $db"
admin -d "$db" -f "$here/supabase_stub.sql"
admin -d postgres -c "ALTER DATABASE $db SET search_path = \"\$user\", public, extensions"
