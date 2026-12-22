-- BE-012, BE-013: what the cleanup job removes, and what it must not.
DELETE FROM auth.users; -- the legacy fixture
SELECT tests.make_user(1);
SELECT set_config('tests.user', (SELECT id::TEXT FROM public.users WHERE auth_id = tests.uid('auth', 1)), true);

-- A tracker archived three years ago, last logged four years ago.
ALTER TABLE public.tracker_items DISABLE TRIGGER USER;
UPDATE public.tracker_items SET is_archived = true, updated_at = now() - INTERVAL '3 years',
    client_updated_at = now() - INTERVAL '3 years', created_at = now() - INTERVAL '5 years';
ALTER TABLE public.tracker_items ENABLE TRIGGER USER;
ALTER TABLE public.completion_logs DISABLE TRIGGER USER;
UPDATE public.completion_logs SET completed_at = now() - INTERVAL '4 years', updated_at = now() - INTERVAL '4 years';
ALTER TABLE public.completion_logs ENABLE TRIGGER USER;

INSERT INTO public.rate_limits (bucket_key, request_count, reset_at)
SELECT 'old-' || n, 1, now() - INTERVAL '1 minute' FROM generate_series(1, 25) n;
INSERT INTO public.rate_limits (bucket_key, request_count, reset_at) VALUES ('current', 1, now() + INTERVAL '1 minute');
INSERT INTO public.auth_rate_limits (ip_address, window_start) VALUES ('192.0.2.1', now() - INTERVAL '2 days'), ('192.0.2.2', now());
INSERT INTO public.user_devices (user_id, device_token, platform, last_seen_at) VALUES
    (current_setting('tests.user')::UUID, 'dead', 'ios', now() - INTERVAL '181 days'),
    (current_setting('tests.user')::UUID, 'quiet', 'ios', now() - INTERVAL '179 days');
INSERT INTO public.digest_deliveries (user_id, local_date, claimed_at) VALUES
    (current_setting('tests.user')::UUID, '2020-01-01', now() - INTERVAL '31 days'),
    (current_setting('tests.user')::UUID, '2020-01-02', now() - INTERVAL '29 days');
INSERT INTO public.billing_events (event_id, event_type, event_at, outcome, request, received_at) VALUES
    ('old', 'RENEWAL', now(), 'applied', '{}', now() - INTERVAL '401 days'),
    ('recent', 'RENEWAL', now(), 'applied', '{}', now() - INTERVAL '399 days');

SELECT tests.become('service_role');
SELECT tests.eq((SELECT p FROM public.purge_operational_rows(10) p)::TEXT, '(10,1,1,1,1)', 'deletes at most one batch per table');
SELECT tests.eq((SELECT p FROM public.purge_operational_rows(10) p)::TEXT, '(10,0,0,0,0)', 'then the next');
SELECT tests.eq((SELECT p FROM public.purge_operational_rows(10) p)::TEXT, '(5,0,0,0,0)', 'until nothing is left');
SELECT tests.eq((SELECT string_agg(bucket_key, ',') FROM public.rate_limits), 'current', 'an open rate-limit window stays');
SELECT tests.eq((SELECT string_agg(ip_address, ',') FROM public.auth_rate_limits), '192.0.2.2', 'a recent sign-in window stays');
SELECT tests.eq((SELECT string_agg(device_token, ',' ORDER BY device_token) FROM public.user_devices), 'quiet,token-1', 'a device used 179 days ago stays');
SELECT tests.eq((SELECT string_agg(event_id, ',') FROM public.billing_events), 'recent', 'a billing event of 399 days stays');
SELECT tests.eq((SELECT count(*) FROM public.digest_deliveries), 1::BIGINT, 'a digest claim of 29 days stays');

SELECT public.purge_tombstones();
SELECT tests.eq((SELECT count(*) FROM public.tracker_items WHERE is_archived), 1::BIGINT, 'the old archived tracker survives cleanup');
SELECT tests.eq((SELECT count(*) FROM public.completion_logs), 1::BIGINT, 'and so does its history');

-- BE-004: the edge service deletes the auth user and nothing else.
SELECT tests.become('postgres');
DELETE FROM auth.users WHERE id = tests.uid('auth', 1);
SELECT tests.eq((SELECT count(*) FROM public.digest_deliveries), 0::BIGINT, 'deleting the account removes its digest claims too');
