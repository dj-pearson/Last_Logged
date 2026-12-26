-- BE-009, BE-010: conflict rule, cursor, tombstones, derived last completion.
SELECT tests.make_user(1);
SELECT tests.make_user(2);
SELECT set_config('tests.user', (SELECT id::TEXT FROM public.users WHERE auth_id = tests.uid('auth', 1)), true);

-- What PostgREST runs for `POST /tracker_items?on_conflict=id` with
-- `Prefer: resolution=merge-duplicates`.
CREATE FUNCTION pg_temp.push(p_name TEXT, p_edited TIMESTAMPTZ, p_deleted TIMESTAMPTZ DEFAULT NULL,
    p_last TIMESTAMPTZ DEFAULT NULL)
RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE v_rows BIGINT;
BEGIN
    INSERT INTO public.tracker_items (id, user_id, name, category_id, client_updated_at, deleted_at, last_completed_at)
    VALUES (tests.uid('tracker', 1), current_setting('tests.user')::UUID, p_name, tests.uid('category', 1),
        p_edited, p_deleted, p_last)
    ON CONFLICT (id) DO UPDATE SET user_id = EXCLUDED.user_id, name = EXCLUDED.name,
        category_id = EXCLUDED.category_id, client_updated_at = EXCLUDED.client_updated_at,
        deleted_at = EXCLUDED.deleted_at, last_completed_at = EXCLUDED.last_completed_at;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RETURN v_rows;
END;
$$;
CREATE FUNCTION pg_temp.tracker() RETURNS public.tracker_items LANGUAGE sql AS $$
    SELECT * FROM public.tracker_items WHERE id = tests.uid('tracker', 1)
$$;
UPDATE public.tracker_items SET client_updated_at = client_updated_at WHERE id = tests.uid('tracker', 1);

SELECT tests.login(tests.uid('auth', 1));

-- ---- last edit wins ----
-- make_user stamps rows with the transaction time, so "newer" is after now().
SELECT tests.eq(pg_temp.push('Newer', clock_timestamp()), 1::BIGINT, 'a newer edit is written');
SELECT tests.eq((pg_temp.tracker()).name, 'Newer', 'and is what the server holds');
SELECT set_config('tests.cursor', (pg_temp.tracker()).updated_at::TEXT, true);
SELECT tests.eq(pg_temp.push('Stale', now() - INTERVAL '7 days'), 0::BIGINT,
    'an edit from a week ago is dropped without an error');
SELECT tests.eq((pg_temp.tracker()).name, 'Newer', 'the newer row stays, and the client can pull it');
SELECT tests.eq((pg_temp.tracker()).updated_at::TEXT, current_setting('tests.cursor'), 'a dropped edit does not move the cursor');
SELECT tests.eq(pg_temp.push('Same time', (pg_temp.tracker()).client_updated_at), 1::BIGINT,
    'an edit with the same timestamp is accepted, so a retry succeeds');

SELECT tests.eq(pg_temp.push('From 2099', '2099-01-01T00:00:00Z'), 1::BIGINT, 'an edit from a fast clock is accepted');
SELECT tests.ok((pg_temp.tracker()).client_updated_at <= clock_timestamp(), 'but stamped no later than now');
SELECT tests.eq(pg_temp.push('After 2099', clock_timestamp()), 1::BIGINT, 'so later edits still win');

-- ---- cursor ----
UPDATE public.tracker_items SET updated_at = '1999-01-01' WHERE id = tests.uid('tracker', 1);
SELECT tests.ok((pg_temp.tracker()).updated_at > now(), 'updated_at sent by a client is ignored');

-- 2500 logs, inserted in the batches a client would send, then pulled in pages.
INSERT INTO public.completion_logs (user_id, tracker_item_id, completed_at)
SELECT current_setting('tests.user')::UUID, tests.uid('tracker', 1), '2026-01-01'::TIMESTAMPTZ - n * INTERVAL '1 hour'
FROM generate_series(1, 2500) n;
DO $$
DECLARE
    v_at TIMESTAMPTZ := '-infinity';
    v_id UUID := '00000000-0000-0000-0000-000000000000';
    v_seen UUID[] := '{}';
    v_page UUID[];
    v_pages INTEGER := 0;
BEGIN
    LOOP
        SELECT array_agg(id ORDER BY updated_at, id), max(updated_at) INTO v_page, v_at
        FROM (SELECT id, updated_at FROM public.completion_logs
              WHERE (updated_at, id) > (v_at, v_id) ORDER BY updated_at, id LIMIT 500) p;
        EXIT WHEN v_page IS NULL;
        v_id := v_page[array_length(v_page, 1)];
        v_seen := v_seen || v_page;
        v_pages := v_pages + 1;
    END LOOP;
    PERFORM tests.eq(array_length(v_seen, 1), 2501, 'paging by (updated_at, id) returns every row');
    PERFORM tests.eq((SELECT count(DISTINCT x) FROM unnest(v_seen) x), 2501::BIGINT, 'and no row twice');
    PERFORM tests.eq(v_pages, 6, 'in six pages');
END;
$$;

-- ---- logs and categories take part too ----
UPDATE public.completion_logs SET notes = 'edited', client_updated_at = clock_timestamp() WHERE id = tests.uid('log', 1);
SELECT tests.eq((SELECT id FROM public.completion_logs ORDER BY updated_at DESC, id DESC LIMIT 1), tests.uid('log', 1),
    'an edited log comes back to the front of the change feed');
SELECT tests.eq(tests.rows(format($$UPDATE public.completion_logs SET notes = 'old', client_updated_at = '2020-01-01' WHERE id = %L$$,
    tests.uid('log', 1))), 0::BIGINT, 'a stale log edit is dropped');
SELECT tests.eq(tests.rows($$UPDATE public.tracker_categories SET name = 'old', client_updated_at = '2020-01-01'$$),
    0::BIGINT, 'a stale category edit is dropped');

-- ---- last_completed_at is derived ----
SELECT tests.eq((pg_temp.tracker()).last_completed_at, '2026-01-01T00:00:00Z'::TIMESTAMPTZ, 'latest live log');
INSERT INTO public.completion_logs (id, user_id, tracker_item_id, completed_at)
VALUES (tests.uid('extra', 1), current_setting('tests.user')::UUID, tests.uid('tracker', 1), '2026-03-01T00:00:00Z');
SELECT tests.eq((pg_temp.tracker()).last_completed_at, '2026-03-01T00:00:00Z'::TIMESTAMPTZ, 'a new log moves it');
SELECT pg_temp.push('Renamed on a device that never saw that log', clock_timestamp(), NULL, '2026-01-01');
SELECT tests.eq((pg_temp.tracker()).last_completed_at, '2026-03-01T00:00:00Z'::TIMESTAMPTZ,
    'a tracker push cannot take it back');
UPDATE public.completion_logs SET completed_at = '2026-02-01', client_updated_at = clock_timestamp() WHERE id = tests.uid('extra', 1);
SELECT tests.eq((pg_temp.tracker()).last_completed_at, '2026-02-01T00:00:00Z'::TIMESTAMPTZ, 'editing the date moves it');

-- ---- tombstones ----
SELECT tests.eq(tests.rows(format($$UPDATE public.completion_logs SET deleted_at = '1970-01-01', client_updated_at = clock_timestamp()
    WHERE id = %L$$, tests.uid('extra', 1))), 1::BIGINT, 'the owner can soft delete a log');
SELECT tests.ok((SELECT deleted_at > now() - INTERVAL '1 minute' FROM public.completion_logs WHERE id = tests.uid('extra', 1)),
    'and pull the tombstone, stamped with server time');
SELECT tests.eq((pg_temp.tracker()).last_completed_at, '2026-01-01T00:00:00Z'::TIMESTAMPTZ, 'the deleted log no longer counts');
SELECT tests.eq(tests.rows(format($$UPDATE public.completion_logs SET deleted_at = NULL, client_updated_at = '2020-01-01' WHERE id = %L$$,
    tests.uid('extra', 1))), 0::BIGINT, 'a device with an old copy cannot bring it back');
SELECT tests.eq(pg_temp.push('Gone', clock_timestamp(), clock_timestamp()), 1::BIGINT, 'the owner can soft delete a tracker');
SELECT tests.ok((pg_temp.tracker()).deleted_at IS NOT NULL, 'and pull its tombstone');
SELECT tests.eq(tests.rows($$UPDATE public.tracker_categories SET deleted_at = now(), client_updated_at = clock_timestamp()$$),
    1::BIGINT, 'the owner can soft delete a category');
UPDATE public.completion_logs SET deleted_at = now(), client_updated_at = clock_timestamp();
SELECT tests.ok((pg_temp.tracker()).last_completed_at IS NULL, 'no live logs means no last completion');

SELECT tests.login(tests.uid('auth', 2));
SELECT tests.eq((SELECT count(*) FROM public.completion_logs WHERE deleted_at IS NOT NULL)
    + (SELECT count(*) FROM public.tracker_items WHERE deleted_at IS NOT NULL)
    + (SELECT count(*) FROM public.tracker_categories WHERE deleted_at IS NOT NULL), 0::BIGINT,
    'another user cannot see the tombstones');
SELECT tests.eq(tests.rows(format($$UPDATE public.completion_logs SET deleted_at = now() WHERE id = %L$$, tests.uid('log', 1))),
    0::BIGINT, 'another user cannot soft delete my log');

-- ---- purge ----
SELECT tests.fails($$SELECT * FROM public.purge_tombstones()$$, '42501', 'clients cannot run the purge');
SELECT tests.become('service_role');
SELECT tests.eq((SELECT p::TEXT FROM public.purge_tombstones(90, 1000) p), '(0,0,0)', 'fresh tombstones are kept');
SELECT tests.fails($$SELECT * FROM public.purge_tombstones(1, 1000)$$, '22023', 'a dangerously short retention is refused');

RESET ROLE;
SELECT tests.make_user(3);
ALTER TABLE public.completion_logs DISABLE TRIGGER USER;
ALTER TABLE public.tracker_items DISABLE TRIGGER USER;
ALTER TABLE public.tracker_categories DISABLE TRIGGER USER;
UPDATE public.completion_logs SET deleted_at = now() - INTERVAL '91 days' WHERE deleted_at IS NOT NULL;
UPDATE public.tracker_items SET deleted_at = now() - INTERVAL '89 days' WHERE id = tests.uid('tracker', 1);
UPDATE public.tracker_categories SET deleted_at = now() - INTERVAL '91 days'
    WHERE id IN (tests.uid('category', 1), tests.uid('category', 3));
ALTER TABLE public.completion_logs ENABLE TRIGGER USER;
ALTER TABLE public.tracker_items ENABLE TRIGGER USER;
ALTER TABLE public.tracker_categories ENABLE TRIGGER USER;
SELECT tests.become('service_role');
SELECT tests.eq((SELECT p::TEXT FROM public.purge_tombstones(90, 1000) p), '(1000,0,0)', 'the purge works in batches');
SELECT * FROM public.purge_tombstones(90, 5000);
SELECT tests.eq((SELECT count(*) FROM public.completion_logs WHERE deleted_at IS NOT NULL), 0::BIGINT, 'expired log tombstones go');
SELECT tests.ok(EXISTS (SELECT 1 FROM public.tracker_items WHERE id = tests.uid('tracker', 1)), 'a tracker tombstone inside retention stays');
SELECT tests.ok(EXISTS (SELECT 1 FROM public.tracker_items WHERE id = tests.uid('tracker', 3)
    AND category_id = tests.uid('category', 3)), 'a live tracker survives its category''s expired tombstone');
SELECT tests.ok(EXISTS (SELECT 1 FROM public.completion_logs WHERE id = tests.uid('log', 3)), 'and so does its history');
