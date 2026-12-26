-- Rows as a database from before the 20261222 migrations could hold them,
-- including the damage the old rules allowed. Checked by upgrade.test.sql.
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
    ('aaaaaaaa-0000-4000-8000-000000000001', 'has-profile@example.test', NULL),
    ('aaaaaaaa-0000-4000-8000-000000000002', 'no-profile@example.test',
        '{"full_name": "No Profile", "agreed_to_terms_at": "2026-02-03T04:05:06Z"}'),
    ('aaaaaaaa-0000-4000-8000-000000000003', 'second@example.test', NULL);

INSERT INTO public.users (id, auth_id, display_name, subscription_tier) VALUES
    ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', repeat('n', 300), 'free'),
    ('bbbbbbbb-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000003', 'Second', 'premium');

INSERT INTO public.tracker_categories (id, user_id, name, icon_name, color_hex) VALUES
    ('cccccccc-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000001', 'Private name', 'house.fill', 'red'),
    ('cccccccc-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000001', repeat('c', 80), '', '#4A90D9');

INSERT INTO public.tracker_items (id, user_id, name, category_id, reminder_interval_days, last_completed_at, updated_at) VALUES
    ('dddddddd-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000001', repeat('x', 1000000),
        'cccccccc-0000-4000-8000-000000000001', -5, NULL, '2026-01-05T00:00:00Z'),
    ('dddddddd-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000001', '   ',
        'cccccccc-0000-4000-8000-000000000001', 99999, '2020-01-01', '2026-01-05T00:00:00Z'),
    -- Another user's tracker filed under the first user's category.
    ('dddddddd-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-000000000003', 'Stray',
        'cccccccc-0000-4000-8000-000000000001', 30, '2026-01-04', '2026-01-05T00:00:00Z'),
    ('dddddddd-0000-4000-8000-000000000004', 'bbbbbbbb-0000-4000-8000-000000000001', 'Endless',
        'cccccccc-0000-4000-8000-000000000001', 30, 'infinity', '2026-01-05T00:00:00Z');

INSERT INTO public.completion_logs (id, user_id, tracker_item_id, completed_at, notes, created_at) VALUES
    ('eeeeeeee-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000001',
        'dddddddd-0000-4000-8000-000000000001', '2026-01-02T00:00:00Z', repeat('y', 5000), '2026-01-03T00:00:00Z'),
    ('eeeeeeee-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-000000000001',
        'dddddddd-0000-4000-8000-000000000004', 'infinity', NULL, '2026-01-04T00:00:00Z'),
    -- A log on a tracker its owner cannot see.
    ('eeeeeeee-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000003',
        'dddddddd-0000-4000-8000-000000000001', '2026-01-02T00:00:00Z', NULL, '2026-01-03T00:00:00Z');

INSERT INTO public.user_devices (user_id, device_token, platform) VALUES
    ('bbbbbbbb-0000-4000-8000-000000000001', 'legacy-ios', 'iOS'),
    ('bbbbbbbb-0000-4000-8000-000000000001', 'legacy-unknown', 'toaster');
