# SQL tests

```bash
supabase/tests/run.sh
```

Applies every migration to a throwaway Postgres 16 and runs each `*.test.sql` in a transaction that is rolled
back. Without `PGHOST` it starts its own server from the local Postgres binaries (set `PG_BIN` if they aren't in
a usual place). CI sets `PGHOST` and runs the same command. Never point it at a real project.

- `setup/supabase_stub.sql` recreates what the migrations need from Supabase: the API roles with their default
  grants, `auth.users`, `auth.uid()`, and a `postgres` role that isn't a superuser and doesn't own `auth.users`.
- `fixtures/legacy.sql` is loaded after the older migrations and before the 20261222 ones, so the data repair in
  those is tested. Every migration from 20261222 on is applied twice; write new ones so they can be re-run.
- `schema.test.sql` fails when a public table has no RLS, a `SECURITY DEFINER` function has no `search_path`, or
  a client role gains a grant that isn't on its list. Extend the list when you mean to.
- `concurrency.sh` runs last, on several connections at once, for what one transaction can't show.
- Helpers (`tests.login`, `tests.eq`, `tests.fails`, `tests.rows`) are in `setup/helpers.sql`.
