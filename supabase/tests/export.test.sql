-- BE-015: the export is complete, belongs to one user, and leaks no push token.
SELECT tests.make_user(1);
SELECT tests.make_user(2);
SELECT set_config('tests.user', (SELECT id::TEXT FROM public.users WHERE auth_id = tests.uid('auth', 1)), true);
INSERT INTO public.completion_logs (user_id, tracker_item_id, completed_at, notes)
SELECT current_setting('tests.user')::UUID, tests.uid('tracker', 1), '2025-06-01'::TIMESTAMPTZ - n * INTERVAL '1 hour', 'note ' || n
FROM generate_series(1, 2500) n;
UPDATE public.completion_logs SET deleted_at = now(), client_updated_at = clock_timestamp() WHERE notes = 'note 2500';
UPDATE public.user_devices SET device_token = 'secret-push-token-1234', device_name = 'Phone' WHERE device_token = 'token-1';
UPDATE public.users SET agreed_to_terms_at = '2026-02-03T04:05:06.789Z', display_name = 'Ann' WHERE id = current_setting('tests.user')::UUID;
INSERT INTO public.billing_purchases VALUES (current_setting('tests.user')::UUID, 'txn-1', true, true, NULL, now());

SELECT tests.become('service_role');
CREATE TEMP TABLE export AS SELECT public.export_user_data(tests.uid('auth', 1))::JSONB AS doc;
SELECT tests.eq((SELECT jsonb_array_length(doc -> 'completionLogs') FROM export), 2500, 'every live log is there, past 1,000');
SELECT tests.ok((SELECT doc::TEXT NOT LIKE '%note 2500%' FROM export), 'a deleted log is not');
SELECT tests.eq((SELECT doc -> 'completionLogs' -> 0 ->> 'completedAt' FROM export), '2026-01-01T00:00:00.000Z', 'newest first, in UTC with milliseconds');
SELECT tests.eq((SELECT string_agg(k, ',' ORDER BY k COLLATE "C") FROM export, jsonb_object_keys(doc) k),
    'activity,categories,completionLogs,devices,exportedAt,platform,profile,purchases,schemaVersion,trackerItems', 'top-level keys');
SELECT tests.eq((SELECT string_agg(k, ',' ORDER BY k COLLATE "C") FROM export, jsonb_object_keys(doc -> 'trackerItems' -> 0) k),
    'categoryId,createdAt,iconName,id,isArchived,lastCompletedAt,name,reminderIntervalDays,sortOrder,updatedAt', 'tracker keys match the apps');
SELECT tests.eq((SELECT doc -> 'profile' ->> 'email' FROM export), 'user1@example.test', 'profile has the email');
SELECT tests.eq((SELECT doc -> 'profile' ->> 'agreedToTermsAt' FROM export), '2026-02-03T04:05:06.789Z', 'and the terms date');
SELECT tests.eq((SELECT doc -> 'devices' -> 0 ->> 'pushToken' FROM export), 'redacted, ends in 1234', 'the push token is redacted');
SELECT tests.ok((SELECT doc::TEXT NOT LIKE '%secret-push%' FROM export), 'and appears nowhere else');
SELECT tests.eq((SELECT jsonb_array_length(doc -> 'purchases') || '/' || jsonb_array_length(doc -> 'activity') FROM export), '1/1', 'purchases and activity are there');
SELECT tests.ok((SELECT doc::TEXT NOT LIKE '%' || tests.uid('tracker', 2) || '%' FROM export), 'nothing of another user');
SELECT tests.ok(public.export_user_data(tests.uid('auth', 404)) IS NULL, 'no profile gives NULL');
DELETE FROM public.completion_logs; DELETE FROM public.user_devices;
SELECT tests.eq((public.export_user_data(tests.uid('auth', 1)) -> 'completionLogs')::TEXT, '[]', 'an empty table is an empty list');
