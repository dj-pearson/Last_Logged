#!/usr/bin/env bash
# Called by run.sh with the test database in $1. Unlike the *.test.sql files it
# needs several connections and committed rows.
set -euo pipefail
DB="$1"
sql() { psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB" "$@"; }

sql >/dev/null <<'SQL'
SELECT tests.make_user(n) FROM generate_series(9001, 9040) n;
INSERT INTO public.tracker_items (user_id, name, category_id, reminder_interval_days)
SELECT c.user_id, 'Bulk', c.id, 5 FROM public.tracker_categories c
JOIN generate_series(9001, 9040) n ON c.id = tests.uid('category', n), generate_series(1, 65);
UPDATE public.user_devices SET last_seen_at = '2027-05-31';
UPDATE public.users SET timezone = 'UTC', reminder_hour = 9;
SQL

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
pids=()
for n in 1 2 3 4 5 6 7 8; do
  # Each run loops, as the service does.
  { for _ in 1 2 3 4 5 6; do
      sql -c "SELECT user_id FROM public.claim_reminder_digests(10, '2027-06-01T09:00:00Z')"
    done; } >"$out/$n" &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done

total="$(cat "$out"/* | wc -l | tr -d ' ')"
unique="$(sort -u "$out"/* | wc -l | tr -d ' ')"
if [ "$total" = 40 ] && [ "$unique" = 40 ]; then
  echo "PASS concurrency.sh (8 parallel digest runs, 40 users, 40 claims)"
else
  echo "FAIL concurrency.sh: $total claims for $unique of 40 users"
  exit 1
fi
