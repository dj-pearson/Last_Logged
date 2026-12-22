-- Rules every public object has to follow, so a new table or function cannot
-- quietly skip them.
SELECT tests.eq(
    (SELECT string_agg(c.relname, ', ' ORDER BY c.relname)
     FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace
       AND c.relkind IN ('r', 'p') AND NOT c.relrowsecurity),
    NULL::TEXT, 'every public table has RLS enabled');

SELECT tests.eq(
    (SELECT string_agg(p.oid::regprocedure::TEXT, ', ')
     FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
       AND NOT EXISTS (SELECT 1 FROM unnest(p.proconfig) s WHERE s LIKE 'search_path=%')),
    NULL::TEXT, 'every SECURITY DEFINER function pins its search_path');

-- Views run as their owner and would bypass RLS unless security_invoker is set.
SELECT tests.eq(
    (SELECT string_agg(c.relname, ', ') FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('v', 'm')
       AND NOT COALESCE(c.reloptions @> ARRAY['security_invoker=true'], false)),
    NULL::TEXT, 'no public view bypasses RLS');

SELECT tests.eq(
    (SELECT string_agg(DISTINCT table_name::TEXT, ', ') FROM information_schema.role_table_grants
     WHERE table_schema = 'public' AND grantee IN ('anon', 'PUBLIC')),
    NULL::TEXT, 'anon has no grant on any public table');

-- The complete list of what the public API can call or write. Extend it on
-- purpose, never by accident.
SELECT tests.eq(
    (SELECT string_agg(p.oid::regprocedure::TEXT, ', ' ORDER BY p.proname)
     FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
       AND has_function_privilege('anon', p.oid, 'EXECUTE')),
    NULL::TEXT, 'anon can execute no public function');
SELECT tests.eq(
    (SELECT string_agg(p.proname, ',' ORDER BY p.proname COLLATE "C")
     FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
       AND has_function_privilege('authenticated', p.oid, 'EXECUTE')),
    'get_user_id,register_device,unregister_device',
    'authenticated can execute only the client functions');
SELECT tests.eq(
    (SELECT string_agg(table_name || ':' || privilege_type, ' ' ORDER BY table_name COLLATE "C", privilege_type COLLATE "C")
     FROM information_schema.role_table_grants
     WHERE table_schema = 'public' AND grantee = 'authenticated'),
    'audit_log:SELECT completion_logs:INSERT completion_logs:SELECT completion_logs:UPDATE '
    || 'tracker_categories:INSERT tracker_categories:SELECT tracker_categories:UPDATE '
    || 'tracker_items:INSERT tracker_items:SELECT tracker_items:UPDATE '
    || 'user_devices:SELECT users:SELECT',
    'authenticated has exactly the expected table grants');
SELECT tests.eq(
    (SELECT string_agg(column_name::TEXT, ',' ORDER BY column_name::TEXT COLLATE "C") FROM information_schema.column_privileges
     WHERE table_schema = 'public' AND table_name = 'users'
       AND grantee = 'authenticated' AND privilege_type = 'UPDATE'),
    'agreed_to_terms_at,display_name,reminder_hour,reminders_enabled,timezone',
    'authenticated can update exactly five profile columns');

-- A foreign key without an index makes the parent's delete a table scan.
SELECT tests.eq(
    (SELECT string_agg(k.conname, ', ') FROM pg_constraint k
     WHERE k.contype = 'f' AND k.connamespace = 'public'::regnamespace
       AND NOT EXISTS (SELECT 1 FROM pg_index i
           WHERE i.indrelid = k.conrelid AND i.indpred IS NULL AND i.indkey[0] = ANY (k.conkey))),
    NULL::TEXT, 'every foreign key has a usable index');
