# SQL tests

```bash
supabase/tests/run.sh
```

Applies every migration to a throwaway Postgres 16 with `scripts/apply-migrations.sh`, as a deploy does, and runs
each `*.test.sql` in a transaction that is rolled back. Without `PGHOST` it starts its own server from the local Postgres binaries (set `PG_BIN` if they aren't in
a usual place). CI sets `PGHOST` and runs the same command. Never point it at a real project.

- `setup/supabase_stub.sql` recreates what the migrations need from Supabase: the API roles with their default
  grants, `auth.users`, `auth.uid()`, and a `postgres` role that isn't a superuser and doesn't own `auth.users`.
- `setup/create-db.sh NAME` makes an empty database with the stub loaded; backend CI uses it for its fresh-database run.
- `fixtures/legacy.sql` is loaded after the older migrations and before the 20261222 ones, so the data repair in
  those is tested. The runner must then apply only the newer files, and a second run nothing.
- Every migration is then run again, committed, and once more by `apply-migrations.sh --verify-idempotent`, which compares
  the schema and data before and after each file (`scripts/schema-fingerprint.sql`). Write new ones so they can be re-run:
  `IF NOT EXISTS`, `CREATE OR REPLACE`, `DROP ... IF EXISTS` before `CREATE`, constraints added in a `DO` block only when
  missing, repairs whose `WHERE` matches nothing the second time. When a later migration replaces a function, guard the
  older definition (create only when missing) so re-running the old file can't put it back.
- `schema.test.sql` fails when a public table has no RLS, a `SECURITY DEFINER` function has no `search_path`, or
  a client role gains a grant that isn't on its list. Extend the list when you mean to.
- `concurrency.sh` runs last, on several connections at once, for what one transaction can't show.
- Helpers (`tests.login`, `tests.eq`, `tests.fails`, `tests.rows`) are in `setup/helpers.sql`.
