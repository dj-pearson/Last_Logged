-- BE-016: each limit is refused just past the edge and accepted at it.
SELECT tests.make_user(1);
SELECT set_config('tests.user', (SELECT id::TEXT FROM public.users WHERE auth_id = tests.uid('auth', 1)), true);
SELECT tests.login(tests.uid('auth', 1));

SELECT tests.fails(format('UPDATE public.tracker_items SET name = %L', v), '23514', label)
FROM (VALUES (repeat('a', 101), 'tracker name of 101 refused'), ('', 'empty tracker name refused'),
    ('   ', 'blank tracker name refused')) t (v, label);
SELECT tests.eq(tests.rows(format('UPDATE public.tracker_items SET name = %L', repeat('a', 100))), 1::BIGINT, 'tracker name of 100 accepted');
SELECT tests.fails(format('UPDATE public.tracker_items SET reminder_interval_days = %s', v), '23514', 'interval ' || v || ' refused')
FROM unnest(ARRAY[-5, 0, 3651]) v;
SELECT tests.eq(tests.rows(format('UPDATE public.tracker_items SET reminder_interval_days = %s', v)), 1::BIGINT, 'interval ' || v || ' accepted')
FROM unnest(ARRAY['1', '3650', 'NULL']) v;
SELECT tests.fails(format('UPDATE public.tracker_items SET icon_name = %L', repeat('i', 101)), '23514', 'long icon name refused');
SELECT tests.fails(format('UPDATE public.tracker_categories SET name = %L', repeat('c', 51)), '23514', 'category name of 51 refused');
SELECT tests.eq(tests.rows(format('UPDATE public.tracker_categories SET name = %L', repeat('c', 50))), 1::BIGINT, 'category name of 50 accepted');
SELECT tests.fails(format('UPDATE public.tracker_categories SET color_hex = %L', v), '23514', 'color ' || quote_literal(v) || ' refused')
FROM unnest(ARRAY['red', '#12345', '#1234567', '#GGGGGG', E'#123456\n']) v;
SELECT tests.eq(tests.rows($$UPDATE public.tracker_categories SET color_hex = '#4f46e5'$$), 1::BIGINT, 'lowercase color accepted');
SELECT tests.fails($$UPDATE public.tracker_categories SET icon_name = ''$$, '23514', 'empty icon name refused');
SELECT tests.fails(format('UPDATE public.completion_logs SET notes = %L', repeat('n', 2001)), '23514', 'note of 2001 refused');
SELECT tests.eq(tests.rows(format('UPDATE public.completion_logs SET notes = %L', repeat('n', 2000))), 1::BIGINT, 'note of 2000 accepted');
SELECT tests.fails(format('UPDATE public.completion_logs SET completed_at = %L', v), '23514', 'completion date ' || v || ' refused')
FROM unnest(ARRAY['infinity', '-infinity', '10000-01-01', '0001-01-01 BC']) v;
SELECT tests.fails($$INSERT INTO public.completion_logs (user_id, tracker_item_id, client_updated_at)
    VALUES (current_setting('tests.user')::UUID, tests.uid('tracker', 1), '-infinity')$$, '23514', 'infinite edit time refused');
SELECT tests.fails($$UPDATE public.tracker_items SET created_at = 'infinity'$$, '23514', 'infinite creation date refused');
SELECT tests.fails(format('UPDATE public.users SET display_name = %L', repeat('d', 101)), '23514', 'display name of 101 refused');
SELECT tests.fails($$INSERT INTO public.tracker_items (user_id, name, category_id)
    VALUES (current_setting('tests.user')::UUID, 'x', NULL)$$, '23502', 'a tracker needs a category');

-- ---- row caps ----
SELECT tests.eq(tests.rows($$INSERT INTO public.tracker_categories (user_id, name, icon_name, color_hex)
    SELECT current_setting('tests.user')::UUID, 'c', 'i', '#000000' FROM generate_series(1, 499)$$), 499::BIGINT, '500 categories accepted');
SELECT tests.fails($$INSERT INTO public.tracker_categories (user_id, name, icon_name, color_hex)
    VALUES (current_setting('tests.user')::UUID, 'c', 'i', '#000000')$$, '23514', 'category 501 refused');
SELECT tests.eq(tests.rows($$INSERT INTO public.tracker_categories (id, user_id, name, icon_name, color_hex)
    VALUES (tests.uid('category', 1), current_setting('tests.user')::UUID, 'still editable', 'i', '#000000')
    ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name$$), 1::BIGINT, 'existing rows can still be edited at the cap');
SELECT tests.fails($$INSERT INTO public.tracker_items (user_id, name, category_id)
    SELECT current_setting('tests.user')::UUID, 'x', tests.uid('category', 1) FROM generate_series(1, 5000)$$, '23514',
    'tracker 5001 refused');
SELECT tests.become('service_role');
SELECT tests.fails($$INSERT INTO public.user_devices (user_id, device_token, platform)
    VALUES (current_setting('tests.user')::UUID, 't', 'windows')$$, '23514', 'unknown platform refused');

RESET ROLE;
SELECT tests.ok((SELECT convalidated FROM pg_constraint WHERE conname = 'tracker_items_name_length'), 'checks are validated');
SELECT tests.eq((SELECT count(*) FROM pg_constraint WHERE connamespace = 'public'::regnamespace AND NOT convalidated),
    0::BIGINT, 'no constraint is left unvalidated');
