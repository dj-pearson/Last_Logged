#!/usr/bin/env bash
# db-backup.sh OUTPUT_DIR
# Dumps the public and auth schemas of the database in DATABASE_URL to a
# timestamped file, checks that the file is readable, and writes a checksum
# and the row counts next to it. The dump holds personal data: encrypt it
# before it leaves the server.
set -euo pipefail
umask 077

: "${DATABASE_URL:?Set DATABASE_URL to a role that can read the auth schema}"
out_dir="${1:?Usage: db-backup.sh OUTPUT_DIR}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$out_dir"
name="lastlogged-$(date -u +%Y%m%dT%H%M%SZ).dump"

pg_dump --dbname="$DATABASE_URL" --format=custom --no-owner \
  --schema=public --schema=auth --file="$out_dir/$name.partial"
pg_restore --list "$out_dir/$name.partial" > /dev/null
mv "$out_dir/$name.partial" "$out_dir/$name"
(cd "$out_dir" && sha256sum "$name" > "$name.sha256")
psql "$DATABASE_URL" -XqAt -v ON_ERROR_STOP=1 -f "$here/db-row-counts.sql" > "$out_dir/$name.counts"

echo "$out_dir/$name"
