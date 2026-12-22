-- BE-006, BE-008: select, insert, update and delete per table for the owner,
-- another user and anon.
SELECT tests.make_user(1);
SELECT tests.make_user(2);
INSERT INTO public.auth_rate_limits (ip_address) VALUES ('203.0.113.9');
INSERT INTO public.rate_limits (bucket_key, reset_at) VALUES ('global:203.0.113.9', now());

CREATE FUNCTION pg_temp.user_id(p_n INTEGER) RETURNS UUID LANGUAGE sql SECURITY DEFINER AS $$
    SELECT id FROM public.users WHERE auth_id = tests.uid('auth', p_n)
$$;

-- ---- anon: nothing at all ----
SELECT tests.become('anon');
SELECT tests.fails(format('SELECT 1 FROM public.%I', t), '42501', 'anon select ' || t),
       tests.fails(format('INSERT INTO public.%I DEFAULT VALUES', t), '42501', 'anon insert ' || t),
       tests.fails(format('DELETE FROM public.%I', t), '42501', 'anon delete ' || t),
       tests.fails(format('TRUNCATE public.%I', t), '42501', 'anon truncate ' || t)
FROM unnest(ARRAY['users', 'tracker_categories', 'tracker_items', 'completion_logs', 'user_devices',
    'audit_log', 'auth_rate_limits', 'rate_limits', 'billing_events', 'billing_purchases']) t;
SELECT tests.fails($$UPDATE public.auth_rate_limits SET locked_until = '2099-01-01'$$, '42501',
    'anon cannot lock out an IP address');
SELECT tests.fails($$SELECT public.get_user_id()$$, '42501', 'anon cannot call get_user_id');
SELECT tests.fails($$SELECT public.register_device('t', 'ios', NULL)$$, '42501', 'anon cannot register a device');

-- ---- signed in: no access to operational tables ----
SELECT tests.login(tests.uid('auth', 2));
SELECT tests.fails(format('SELECT 1 FROM public.%I', t), '42501', 'authenticated select ' || t),
       tests.fails(format('INSERT INTO public.%I DEFAULT VALUES', t), '42501', 'authenticated insert ' || t),
       tests.fails(format('DELETE FROM public.%I', t), '42501', 'authenticated delete ' || t)
FROM unnest(ARRAY['auth_rate_limits', 'rate_limits', 'billing_events', 'billing_purchases']) t;
SELECT tests.fails($$UPDATE public.auth_rate_limits SET locked_until = '2099-01-01'$$, '42501',
    'authenticated cannot lock out an IP address');

-- ---- reads: own rows only ----
SELECT tests.eq((SELECT array_agg(id) FROM public.tracker_categories), ARRAY[tests.uid('category', 2)], 'reads own categories only');
SELECT tests.eq((SELECT array_agg(id) FROM public.tracker_items), ARRAY[tests.uid('tracker', 2)], 'reads own trackers only');
SELECT tests.eq((SELECT array_agg(id) FROM public.completion_logs), ARRAY[tests.uid('log', 2)], 'reads own logs only');
SELECT tests.eq((SELECT array_agg(device_token) FROM public.user_devices), ARRAY['token-2'], 'reads own devices only');
SELECT tests.eq((SELECT count(*) FROM public.audit_log), 1::BIGINT, 'reads own audit entries only');

-- ---- writes on own rows ----
SELECT tests.eq(tests.rows($$UPDATE public.tracker_categories SET name = 'Garage'$$), 1::BIGINT, 'updates own category');
SELECT tests.eq(tests.rows($$UPDATE public.tracker_items SET name = 'Gutter'$$), 1::BIGINT, 'updates own tracker');
SELECT tests.eq(tests.rows($$UPDATE public.completion_logs SET notes = 'done'$$), 1::BIGINT, 'updates own log');
SELECT tests.eq(tests.rows(format($$INSERT INTO public.tracker_items (user_id, name, category_id) VALUES (%L, 'New', %L)$$,
    pg_temp.user_id(2), tests.uid('category', 2))), 1::BIGINT, 'inserts own tracker');
SELECT tests.fails(format('DELETE FROM public.%I', t), '42501', 'hard delete refused on ' || t)
FROM unnest(ARRAY['tracker_categories', 'tracker_items', 'completion_logs', 'user_devices', 'audit_log', 'users']) t;

-- ---- writes on somebody else's rows ----
SELECT tests.eq(tests.rows(format('UPDATE public.%I SET client_updated_at = now() WHERE user_id = %L', t, pg_temp.user_id(1))),
    0::BIGINT, 'update of another user''s row touches nothing: ' || t)
FROM unnest(ARRAY['tracker_categories', 'tracker_items', 'completion_logs']) t;
SELECT tests.fails(format($$INSERT INTO public.tracker_categories (user_id, name, icon_name, color_hex)
    VALUES (%L, 'x', 'x', '#000000')$$, pg_temp.user_id(1)), '42501', 'category for another user refused');
SELECT tests.fails(format($$INSERT INTO public.tracker_items (user_id, name, category_id) VALUES (%L, 'x', %L)$$,
    pg_temp.user_id(1), tests.uid('category', 1)), '42501', 'tracker for another user refused');
SELECT tests.fails(format($$INSERT INTO public.completion_logs (user_id, tracker_item_id) VALUES (%L, %L)$$,
    pg_temp.user_id(1), tests.uid('tracker', 1)), '42501', 'log for another user refused');
SELECT tests.fails(format($$UPDATE public.tracker_items SET user_id = %L$$, pg_temp.user_id(1)), '42501',
    'giving a tracker away refused');
SELECT tests.fails(format($$INSERT INTO public.tracker_items (id, user_id, name, category_id) VALUES (%L, %L, 'stolen', %L)
    ON CONFLICT (id) DO UPDATE SET user_id = EXCLUDED.user_id, name = EXCLUDED.name$$,
    tests.uid('tracker', 1), pg_temp.user_id(2), tests.uid('category', 2)), '42501',
    'taking over a tracker by upserting its id refused');

-- ---- parents must belong to the same user ----
SELECT tests.fails(format($$INSERT INTO public.tracker_items (user_id, name, category_id) VALUES (%L, 'x', %L)$$,
    pg_temp.user_id(2), tests.uid('category', 1)), '23503', 'tracker in another user''s category refused');
SELECT tests.fails(format($$UPDATE public.tracker_items SET category_id = %L$$, tests.uid('category', 1)), '23503',
    'moving a tracker to another user''s category refused');
SELECT tests.fails(format($$INSERT INTO public.completion_logs (user_id, tracker_item_id) VALUES (%L, %L)$$,
    pg_temp.user_id(2), tests.uid('tracker', 1)), '23503', 'log on another user''s tracker refused');

-- ---- audit log ----
SELECT tests.fails(format($$INSERT INTO public.audit_log (user_id, action, resource_type) VALUES (%L, 'forged', 'user')$$,
    pg_temp.user_id(1)), '42501', 'forging another user''s audit entry refused');
SELECT tests.fails(format($$INSERT INTO public.audit_log (user_id, action, resource_type) VALUES (%L, 'forged', 'user')$$,
    pg_temp.user_id(2)), '42501', 'writing an own audit entry refused');
SELECT tests.fails($$UPDATE public.audit_log SET action = 'edited'$$, '42501', 'editing the audit log refused');

-- ---- push tokens ----
SELECT tests.fails(format($$INSERT INTO public.user_devices (user_id, device_token) VALUES (%L, 'direct')$$,
    pg_temp.user_id(2)), '42501', 'direct token insert refused');
SELECT public.unregister_device('token-1');
SELECT public.register_device('shared-phone', 'ios', 'Phone');
SELECT tests.login(tests.uid('auth', 1));
SELECT tests.ok(EXISTS (SELECT 1 FROM public.user_devices WHERE device_token = 'token-1'),
    'another user cannot unregister my token');
SELECT public.register_device('shared-phone', 'ios', 'Phone');
SELECT tests.ok(EXISTS (SELECT 1 FROM public.user_devices WHERE device_token = 'shared-phone'),
    'the token moves to the account that signed in last');
SELECT tests.login(tests.uid('auth', 2));
SELECT tests.ok(NOT EXISTS (SELECT 1 FROM public.user_devices WHERE device_token = 'shared-phone'),
    'and leaves the previous account');
SELECT public.unregister_device('token-2');
SELECT tests.eq((SELECT count(*) FROM public.user_devices), 0::BIGINT, 'a user can unregister its own token');
SELECT tests.fails($$SELECT public.register_device('t', 'toaster', NULL)$$, '22023', 'unknown platform refused');
SELECT tests.fails($$SELECT public.register_device('  ', 'ios', NULL)$$, '22023', 'blank token refused');
SELECT public.register_device('many-' || n, 'android', NULL) FROM generate_series(1, 30) n;
SELECT tests.eq((SELECT count(*) FROM public.user_devices), 20::BIGINT, 'at most 20 tokens are kept');
SELECT tests.ok(EXISTS (SELECT 1 FROM public.user_devices WHERE device_token = 'many-30'), 'the newest token is kept');
SELECT tests.login(tests.uid('auth', 404));
SELECT tests.fails($$SELECT public.register_device('t', 'ios', NULL)$$, '42501', 'a session without a profile is refused');
