-- What the 20261222 migrations did to fixtures/legacy.sql.
SELECT tests.eq((SELECT count(*) FROM public.users WHERE auth_id = 'aaaaaaaa-0000-4000-8000-000000000002'),
    1::BIGINT, 'missing profile backfilled once, though the migration ran twice');
SELECT tests.eq((SELECT agreed_to_terms_at FROM public.users WHERE auth_id = 'aaaaaaaa-0000-4000-8000-000000000002'),
    '2026-02-03T04:05:06Z'::TIMESTAMPTZ, 'backfill reads the terms date from the metadata');
SELECT tests.eq((SELECT subscription_tier::TEXT FROM public.users WHERE id = 'bbbbbbbb-0000-4000-8000-000000000003'),
    'premium', 'existing tier kept');

SELECT tests.eq((SELECT color_hex FROM public.tracker_categories WHERE id = 'cccccccc-0000-4000-8000-000000000001'),
    '#1A8A7A', 'bad color replaced');
SELECT tests.eq((SELECT length(name) FROM public.tracker_items WHERE id = 'dddddddd-0000-4000-8000-000000000001'),
    100, 'megabyte name cut');
SELECT tests.ok((SELECT reminder_interval_days IS NULL FROM public.tracker_items WHERE id = 'dddddddd-0000-4000-8000-000000000001'),
    'negative interval means no reminder');
SELECT tests.eq((SELECT name FROM public.tracker_items WHERE id = 'dddddddd-0000-4000-8000-000000000002'),
    'Untitled', 'blank name replaced');
SELECT tests.eq((SELECT last_completed_at FROM public.tracker_items WHERE id = 'dddddddd-0000-4000-8000-000000000001'),
    '2026-01-02T00:00:00Z'::TIMESTAMPTZ, 'last completion taken from the logs');
SELECT tests.eq((SELECT count(*) FROM public.completion_logs WHERE client_updated_at = '2026-01-03T00:00:00Z'),
    1::BIGINT, 'old logs keep their creation time as edit time');

SELECT tests.eq((SELECT c.name FROM public.tracker_items i JOIN public.tracker_categories c ON c.id = i.category_id
    WHERE i.id = 'dddddddd-0000-4000-8000-000000000003' AND c.user_id = i.user_id),
    'Other', 'stray tracker moved to a category of its own user');
SELECT tests.eq((SELECT count(*) FROM public.tracker_categories WHERE user_id = 'bbbbbbbb-0000-4000-8000-000000000003'),
    1::BIGINT, 'only one replacement category created');
SELECT tests.ok(NOT EXISTS (SELECT 1 FROM public.completion_logs WHERE id = 'eeeeeeee-0000-4000-8000-000000000002'),
    'log on another user''s tracker removed');
SELECT tests.eq((SELECT array_agg(platform || ':' || device_token) FROM public.user_devices),
    ARRAY['ios:legacy-ios'], 'platform normalized, unusable device removed');
SELECT tests.eq((SELECT last_completed_at FROM public.tracker_items WHERE id = 'dddddddd-0000-4000-8000-000000000004'),
    '2026-01-04T00:00:00Z'::TIMESTAMPTZ, 'an infinite completion date falls back to when the entry was made');
