-- BE-002, BE-003: profile creation and who may write what on public.users.

-- GoTrue inserts as this role, which has no rights on public.users.
SELECT tests.become('supabase_auth_admin');
SAVEPOINT s;
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
    (tests.uid('auth', 1), 'one@example.test',
     '{"full_name": "  Ada  ", "agreed_to_terms_at": "2026-05-06T07:08:09Z"}'),
    (tests.uid('auth', 2), 'two@example.test', '{"agreed_to_terms_at": "yesterday-ish"}'),
    (tests.uid('auth', 3), 'three@example.test', NULL),
    (tests.uid('auth', 4), 'four@example.test',
     jsonb_build_object('name', repeat('g', 300), 'agreed_to_terms_at', '2999-01-01T00:00:00Z')),
    (tests.uid('auth', 5), 'five@example.test', '{"agreed_to_terms_at": "infinity"}');
RESET ROLE;

SELECT tests.eq((SELECT count(*) FROM public.users WHERE auth_id = tests.uid('auth', 1)), 1::BIGINT,
    'one profile per auth user');
SELECT tests.eq((SELECT display_name FROM public.users WHERE auth_id = tests.uid('auth', 1)), 'Ada',
    'full_name is copied and trimmed');
SELECT tests.eq((SELECT agreed_to_terms_at FROM public.users WHERE auth_id = tests.uid('auth', 1)),
    '2026-05-06T07:08:09Z'::TIMESTAMPTZ, 'terms acceptance survives an unconfirmed sign-up');
SELECT tests.eq((SELECT subscription_tier::TEXT FROM public.users WHERE auth_id = tests.uid('auth', 1)), 'free',
    'new profiles are free');
SELECT tests.ok((SELECT agreed_to_terms_at IS NULL FROM public.users WHERE auth_id = tests.uid('auth', 2)),
    'an unreadable terms date does not block sign-up');
SELECT tests.eq((SELECT count(*) FROM public.users WHERE auth_id = tests.uid('auth', 3)), 1::BIGINT,
    'sign-up without metadata works');
SELECT tests.eq((SELECT length(display_name) FROM public.users WHERE auth_id = tests.uid('auth', 4)), 100,
    'a provider name is used and cut to 100 characters');
SELECT tests.ok((SELECT agreed_to_terms_at <= now() FROM public.users WHERE auth_id = tests.uid('auth', 4)),
    'a future terms date is pulled back to now');
SELECT tests.ok((SELECT agreed_to_terms_at IS NULL FROM public.users WHERE auth_id = tests.uid('auth', 5)),
    'an infinite terms date is ignored');

-- What a signed-in client may do to its own row.
SELECT tests.login(tests.uid('auth', 1));
SELECT tests.eq((SELECT count(*) FROM public.users), 1::BIGINT, 'a client sees only its own profile');
SELECT tests.eq(tests.rows($$UPDATE public.users SET display_name = 'Grace', timezone = 'America/Chicago',
    reminder_hour = 7, reminders_enabled = false$$), 1::BIGINT, 'the allowed columns can be updated');
SELECT tests.fails($$UPDATE public.users SET subscription_tier = 'lifetime'$$, '42501',
    'updating the tier is refused');
SELECT tests.fails($$UPDATE public.users SET display_name = 'x', subscription_tier = 'premium'$$, '42501',
    'updating the tier along with an allowed column is refused');
SELECT tests.fails($$INSERT INTO public.users (auth_id, subscription_tier)
    VALUES (tests.uid('auth', 99), 'lifetime')$$, '42501', 'inserting a profile is refused');
SELECT tests.fails($$INSERT INTO public.users (auth_id, subscription_tier)
    VALUES (tests.uid('auth', 1), 'lifetime')
    ON CONFLICT (auth_id) DO UPDATE SET subscription_tier = EXCLUDED.subscription_tier$$, '42501',
    'upserting the tier is refused');
SELECT tests.fails($$UPDATE public.users SET auth_id = tests.uid('auth', 2)$$, '42501',
    'changing auth_id is refused');
SELECT tests.fails($$UPDATE public.users SET id = gen_random_uuid()$$, '42501', 'changing id is refused');
SELECT tests.fails($$DELETE FROM public.users$$, '42501', 'deleting the profile row is refused');

UPDATE public.users SET agreed_to_terms_at = NULL;
SELECT tests.eq((SELECT agreed_to_terms_at FROM public.users), '2026-05-06T07:08:09Z'::TIMESTAMPTZ,
    'accepted terms cannot be cleared');
UPDATE public.users SET agreed_to_terms_at = '-infinity';
SELECT tests.eq((SELECT agreed_to_terms_at FROM public.users), '2026-05-06T07:08:09Z'::TIMESTAMPTZ,
    'or replaced by something that is not a date');
UPDATE public.users SET agreed_to_terms_at = '2999-01-01';
SELECT tests.ok((SELECT agreed_to_terms_at <= now() FROM public.users), 'or dated in the future');
UPDATE public.users SET agreed_to_terms_at = '2026-07-01T00:00:00Z';
SELECT tests.eq((SELECT agreed_to_terms_at FROM public.users), '2026-07-01T00:00:00Z'::TIMESTAMPTZ,
    'terms can be accepted again');
SELECT tests.fails($$UPDATE public.users SET timezone = 'Mars/Olympus'$$, '22023', 'an unknown timezone is refused');
SELECT tests.fails($$UPDATE public.users SET reminder_hour = 24$$, '23514', 'hour 24 is refused');
SELECT tests.eq(tests.rows(format('UPDATE public.users SET display_name = %L WHERE auth_id = %L',
    'x', tests.uid('auth', 2))), 0::BIGINT, 'another profile cannot be updated');

SELECT tests.become('anon');
SELECT tests.fails($$SELECT * FROM public.users$$, '42501', 'anon cannot read profiles');
SELECT tests.fails($$UPDATE public.users SET display_name = 'x'$$, '42501', 'anon cannot update profiles');

SELECT tests.become('service_role');
SELECT tests.eq(tests.rows(format('UPDATE public.users SET subscription_tier = %L WHERE auth_id = %L',
    'premium', tests.uid('auth', 1))), 1::BIGINT, 'the service role can write the tier');

-- Account deletion: one delete on auth.users removes everything.
RESET ROLE;
SELECT tests.make_user(10);
DELETE FROM auth.users WHERE id = tests.uid('auth', 10);
SELECT tests.eq((SELECT count(*) FROM public.completion_logs WHERE id = tests.uid('log', 10)), 0::BIGINT,
    'deleting the auth user cascades to logs');
SELECT tests.eq((SELECT count(*) FROM public.user_devices WHERE device_token = 'token-10'), 0::BIGINT,
    'deleting the auth user cascades to push tokens');
