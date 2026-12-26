-- BE-011: who gets a digest, when, and how often.
DELETE FROM auth.users; -- the legacy fixture
SELECT tests.make_user(1);
CREATE FUNCTION pg_temp.me() RETURNS UUID LANGUAGE sql AS $$
    SELECT id FROM public.users WHERE auth_id = tests.uid('auth', 1)
$$;
-- 65 trackers in all, each with a 10-day reminder and logged at p_at.
CREATE FUNCTION pg_temp.logged_at(p_at TIMESTAMPTZ) RETURNS VOID LANGUAGE sql AS $$
    UPDATE public.completion_logs SET completed_at = p_at, client_updated_at = clock_timestamp()
    WHERE user_id = pg_temp.me();
$$;
CREATE FUNCTION pg_temp.claim(p_now TIMESTAMPTZ) RETURNS INTEGER LANGUAGE sql AS $$
    SELECT count(*)::INTEGER FROM public.claim_reminder_digests(50, p_now)
$$;
CREATE FUNCTION pg_temp.forget() RETURNS VOID LANGUAGE sql AS $$ DELETE FROM public.digest_deliveries $$;

INSERT INTO public.tracker_items (id, user_id, name, category_id)
SELECT tests.uid('many', n), pg_temp.me(), 'Item ' || n, tests.uid('category', 1) FROM generate_series(1, 64) n;
INSERT INTO public.completion_logs (user_id, tracker_item_id, completed_at)
SELECT pg_temp.me(), tests.uid('many', n), '2026-01-01' FROM generate_series(1, 64) n;
UPDATE public.tracker_items SET reminder_interval_days = 10, client_updated_at = clock_timestamp();
UPDATE public.users SET timezone = 'America/Chicago', reminder_hour = 9;
-- The clock in these tests runs through 2027; keep the phone in recent use.
UPDATE public.user_devices SET last_seen_at = '2027-12-31';

-- ---- the due rule ----
SELECT tests.eq(public.is_tracker_due(t.at, t.days, '2027-01-11T00:00:00Z'), t.expected, t.label)
FROM (VALUES
    ('2027-01-01T00:00:00Z'::TIMESTAMPTZ, 10, true, 'due at exactly the interval'),
    ('2027-01-01T00:00:01Z', 10, false, 'not due one second before it'),
    ('2027-01-01T00:00:00Z', 11, false, 'not due a day early'),
    (NULL, 10, true, 'never logged is due'),
    (NULL, NULL, false, 'no reminder is never due'),
    ('2001-01-01T00:00:00Z', NULL, false, 'no reminder is never due, however old')
) t (at, days, expected, label);

-- ---- local hour ----  Chicago is UTC-6 in January.
SELECT tests.eq(pg_temp.claim('2027-01-20T14:59:00Z'), 0, 'nothing at 8:59 local');
SELECT tests.eq(pg_temp.claim('2027-01-20T15:00:00Z'), 1, 'a digest at 9:00 local');
SELECT tests.eq(pg_temp.claim('2027-01-20T15:00:00Z'), 0, 'not twice in the same hour');
SELECT tests.eq(pg_temp.claim('2027-01-20T16:00:00Z'), 0, 'nor an hour later');
SELECT tests.eq((SELECT local_date FROM public.digest_deliveries), '2027-01-20'::DATE, 'claimed under the local date');
SELECT tests.eq(pg_temp.claim('2027-01-21T16:30:00Z'), 1, 'a missed run is caught up within the next hour');
SELECT tests.eq(pg_temp.claim('2027-01-22T17:00:00Z'), 0, 'but not two hours late');
SELECT tests.eq(pg_temp.claim('2027-07-20T14:00:00Z'), 1, 'summer time moves the hour');

UPDATE public.users SET timezone = 'Asia/Kolkata';
SELECT tests.eq(pg_temp.claim('2027-02-01T04:00:00Z'), 1, 'half-hour zones get theirs at the next full UTC hour');
UPDATE public.users SET timezone = 'Pacific/Auckland';
SELECT tests.eq(pg_temp.claim('2027-02-04T20:00:00Z'), 1, 'Auckland in the evening, UTC');
SELECT tests.ok(EXISTS (SELECT 1 FROM public.digest_deliveries WHERE local_date = '2027-02-05'), 'is already the next local day');

-- Chicago, 2027-03-14: 2:00 does not exist. 2027-11-07: 1:00 happens twice.
SELECT pg_temp.forget();
UPDATE public.users SET timezone = 'America/Chicago', reminder_hour = 2;
SELECT tests.eq((SELECT sum(pg_temp.claim(h)) FROM generate_series('2027-03-14T06:00:00Z'::TIMESTAMPTZ, '2027-03-15T04:00:00Z', '1 hour') h),
    1::BIGINT, 'one digest on the day the reminder hour is skipped');
UPDATE public.users SET reminder_hour = 1;
SELECT tests.eq((SELECT sum(pg_temp.claim(h)) FROM generate_series('2027-11-07T05:00:00Z'::TIMESTAMPTZ, '2027-11-08T05:00:00Z', '1 hour') h),
    1::BIGINT, 'one digest on the day the reminder hour repeats');
UPDATE public.users SET reminder_hour = 23;
SELECT tests.eq((SELECT sum(pg_temp.claim(h)) FROM generate_series('2027-05-01T05:00:00Z'::TIMESTAMPTZ, '2027-05-04T04:00:00Z', '1 hour') h),
    3::BIGINT, 'reminder hour 23: once a day for three days');

-- ---- who ----
SELECT pg_temp.forget();
UPDATE public.users SET timezone = 'UTC', reminder_hour = 9, reminders_enabled = false;
SELECT tests.eq(pg_temp.claim('2027-06-01T09:00:00Z'), 0, 'nothing when reminders are off');
UPDATE public.users SET reminders_enabled = true;
UPDATE public.tracker_items SET is_archived = true, client_updated_at = clock_timestamp() WHERE id = tests.uid('many', 1);
SELECT tests.eq(pg_temp.claim('2027-06-01T09:00:00Z'), 0, '64 active reminders: the app handles them');
UPDATE public.tracker_items SET is_archived = false, client_updated_at = clock_timestamp() WHERE id = tests.uid('many', 1);
UPDATE public.tracker_items SET deleted_at = now(), client_updated_at = clock_timestamp() WHERE id = tests.uid('many', 1);
SELECT tests.eq(pg_temp.claim('2027-06-01T09:00:00Z'), 0, 'a deleted tracker does not count');
UPDATE public.tracker_items SET deleted_at = NULL, client_updated_at = clock_timestamp() WHERE id = tests.uid('many', 1);
UPDATE public.tracker_categories SET deleted_at = now(), client_updated_at = clock_timestamp();
SELECT tests.eq(pg_temp.claim('2027-06-01T09:00:00Z'), 0, 'nor do trackers in a deleted category');
UPDATE public.tracker_categories SET deleted_at = NULL, client_updated_at = clock_timestamp();
SELECT pg_temp.logged_at('2027-05-30');
SELECT tests.eq(pg_temp.claim('2027-06-01T09:00:00Z'), 0, 'nothing when nothing is due');
SELECT pg_temp.logged_at('2027-05-01');
UPDATE public.user_devices SET last_seen_at = '2027-01-01';
SELECT tests.eq(pg_temp.claim('2027-06-01T09:00:00Z'), 0, 'nothing for a phone unused for 90 days');
SELECT tests.eq((SELECT count(*) FROM public.digest_deliveries), 0::BIGINT, 'and none of these left a claim behind');
UPDATE public.user_devices SET last_seen_at = '2027-12-31';

-- ---- what ----
UPDATE public.tracker_items SET reminder_interval_days = 2, client_updated_at = clock_timestamp() WHERE id = tests.uid('many', 7);
DELETE FROM public.completion_logs WHERE tracker_item_id = tests.uid('many', 9);
UPDATE public.tracker_items SET client_updated_at = clock_timestamp() WHERE id = tests.uid('many', 9);
CREATE TEMP TABLE result AS SELECT * FROM public.claim_reminder_digests(50, '2027-06-01T09:00:00Z');
SELECT tests.eq((SELECT overdue_count FROM result), 65, 'counts every due tracker');
SELECT tests.eq((SELECT jsonb_array_length(top_items) FROM result), 5, 'names five');
SELECT tests.eq((SELECT top_items -> 0 FROM result), '{"name": "Item 9", "days": null}'::JSONB, 'never logged first');
SELECT tests.eq((SELECT top_items -> 1 FROM result), '{"name": "Item 7", "days": 31}'::JSONB, 'then the highest ratio');
SELECT tests.eq((SELECT devices -> 0 ->> 'token' FROM result), 'token-1', 'with the devices to send to');

-- ---- more users than fit in one page, and more than 1,000 devices ----
SELECT pg_temp.forget();
DO $$
DECLARE v_total INTEGER := 0; v_devices INTEGER := 0; v_page RECORD; v_pages INTEGER := 0;
BEGIN
    FOR n IN 2..121 LOOP
        PERFORM tests.make_user(n);
    END LOOP;
    UPDATE public.users SET timezone = 'UTC', reminder_hour = 9;
    INSERT INTO public.tracker_items (user_id, name, category_id, reminder_interval_days)
    SELECT c.user_id, 'Bulk', c.id, 5 FROM public.tracker_categories c, generate_series(1, 65)
    WHERE c.id <> tests.uid('category', 1);
    INSERT INTO public.user_devices (user_id, device_token, platform, last_seen_at)
    SELECT u.id, 'bulk-' || u.id || n, 'android', '2027-12-31' FROM public.users u, generate_series(1, 10) n;
    UPDATE public.user_devices SET last_seen_at = '2027-12-31';
    LOOP
        SELECT count(*) AS users, sum(jsonb_array_length(devices)) AS devices INTO v_page
        FROM public.claim_reminder_digests(50, '2027-06-02T09:00:00Z');
        EXIT WHEN v_page.users = 0;
        v_total := v_total + v_page.users; v_devices := v_devices + v_page.devices; v_pages := v_pages + 1;
    END LOOP;
    PERFORM tests.eq(v_total, 121, 'paging reaches every user');
    PERFORM tests.eq(v_pages, 3, 'in three pages of up to 50');
    PERFORM tests.eq(v_devices, 1331, 'and every one of 1,331 devices');
END;
$$;

SELECT tests.fails($$UPDATE public.user_devices SET apns_environment = 'staging'$$, '23514', 'unknown APNs environment refused');
