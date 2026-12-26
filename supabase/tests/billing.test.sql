-- BE-005, BE-007: event order, duplicates, transfers and unknown customers.
SELECT tests.make_user(1);
SELECT tests.make_user(2);

-- One event for user p_n (or for the raw id p_id) at hour p_hour.
CREATE FUNCTION pg_temp.event(p_event TEXT, p_n INTEGER, p_action TEXT, p_hour INTEGER,
    p_key TEXT DEFAULT 'sub', p_lifetime BOOLEAN DEFAULT false, p_ids TEXT[] DEFAULT NULL, p_from TEXT[] DEFAULT NULL)
RETURNS JSONB LANGUAGE sql AS $$
    SELECT public.apply_billing_event(jsonb_strip_nulls(jsonb_build_object(
        'event_id', p_event, 'event_type', upper(p_action), 'environment', 'PRODUCTION',
        'event_at', '2026-06-01T00:00:00Z'::TIMESTAMPTZ + p_hour * INTERVAL '1 hour',
        'action', p_action, 'purchase_key', p_key, 'is_lifetime', p_lifetime,
        'expires_at', CASE WHEN p_lifetime THEN NULL ELSE '2026-07-01T00:00:00Z' END,
        'app_user_ids', COALESCE(p_ids, ARRAY[tests.uid('auth', p_n)::TEXT]),
        'transferred_from', p_from)))
$$;
CREATE FUNCTION pg_temp.tier(p_n INTEGER) RETURNS TEXT LANGUAGE sql AS $$
    SELECT subscription_tier::TEXT FROM public.users WHERE auth_id = tests.uid('auth', p_n)
$$;

SELECT tests.become('service_role');
SELECT tests.eq(pg_temp.event('e1', 1, 'grant', 1) ->> 'tier', 'premium', 'a purchase grants premium');
SELECT tests.eq(pg_temp.tier(1), 'premium', 'the tier is stored');
SELECT tests.eq(pg_temp.event('e1', 1, 'grant', 1) ->> 'outcome', 'duplicate', 'the same event id is a duplicate');
SELECT tests.eq((SELECT count(*) FROM public.audit_log WHERE action = 'subscription_tier_changed'), 1::BIGINT,
    'one audit entry, not two');

-- Expiry at hour 2, renewal at hour 3, and the expiry is retried afterwards.
SELECT pg_temp.event('e3', 1, 'grant', 3);
SELECT tests.eq(pg_temp.event('e2', 1, 'revoke', 2) ->> 'outcome', 'stale', 'an older event arriving late is stale');
SELECT tests.eq(pg_temp.tier(1), 'premium', 'and does not downgrade a paying customer');
SELECT tests.eq((SELECT outcome FROM public.billing_events WHERE event_id = 'e2'), 'stale', 'but is on record');
SELECT tests.eq(pg_temp.event('e4', 1, 'revoke', 4) ->> 'tier', 'free', 'a newer expiry ends access');
SELECT tests.eq((SELECT last_billing_event_at FROM public.users WHERE auth_id = tests.uid('auth', 1)),
    '2026-06-01T04:00:00Z'::TIMESTAMPTZ, 'the customer''s last event time is stored');

-- Lifetime, bought while a subscription was running.
SELECT pg_temp.event('e5', 1, 'grant', 5);
SELECT tests.eq(pg_temp.event('e6', 1, 'grant', 6, 'life', true) ->> 'tier', 'lifetime', 'lifetime outranks premium');
SELECT tests.eq(pg_temp.event('e7', 1, 'revoke', 7) ->> 'tier', 'lifetime', 'an expiring subscription leaves lifetime alone');
SELECT tests.eq(pg_temp.event('e8', 1, 'revoke', 8, 'life', true) ->> 'tier', 'free', 'a refunded lifetime purchase ends it');
SELECT tests.eq(pg_temp.event('e9', 1, 'grant', 7, 'life2', true) ->> 'tier', 'lifetime',
    'a late lifetime purchase counts although a newer subscription event came first');

-- A second subscription.
SELECT pg_temp.event('m1', 2, 'grant', 1, 'monthly');
SELECT pg_temp.event('m2', 2, 'grant', 2, 'annual');
SELECT tests.eq(pg_temp.event('m3', 2, 'revoke', 3, 'monthly') ->> 'tier', 'premium', 'one of two subscriptions expiring keeps premium');
SELECT tests.eq(pg_temp.event('m4', 2, 'revoke', 2000, 'monthly') ->> 'tier', 'premium', 'a running purchase counts through the billing retry window');
SELECT tests.eq(pg_temp.event('m5', 2, 'revoke', 3000, 'monthly') ->> 'tier', 'free', 'a purchase that ended over 60 days ago does not count');

-- Transfer from user 1 to user 2.
SELECT tests.eq(pg_temp.event('t1', 2, 'transfer', 3001, NULL, NULL, NULL, ARRAY[upper(tests.uid('auth', 1)::TEXT)]) ->> 'tier',
    'lifetime', 'the receiving side gets the purchase');
SELECT tests.eq(pg_temp.tier(1), 'free', 'the losing side gives it up');
SELECT pg_temp.event('t0', 1, 'grant', 3000, 'life2', true);
SELECT tests.eq(pg_temp.tier(1), 'free', 'a late older event does not hand it back');

-- Unknown customers.
SELECT tests.eq(pg_temp.event('a1', NULL, 'grant', 1, 'anon-life', true, ARRAY['$RCAnonymousID:abc']) ->> 'outcome',
    'unknown_user', 'an anonymous purchase is reported as unmatched');
SELECT tests.eq((SELECT outcome FROM public.billing_events WHERE event_id = 'a1'), 'unknown_user', 'and recorded');
SELECT tests.eq(pg_temp.event('a2', 1, 'grant', 9, 'sub', false,
    ARRAY[tests.uid('auth', 1)::TEXT, '$RCAnonymousID:abc']) ->> 'tier', 'lifetime',
    'the next event that links the anonymous id applies it');
SELECT tests.eq((SELECT outcome FROM public.billing_events WHERE event_id = 'a1'), 'applied', 'and marks it applied');

SELECT tests.eq(pg_temp.event('u1', 3, 'grant', 1) ->> 'outcome', 'unknown_user', 'an event before the profile is unmatched');
RESET ROLE;
SELECT tests.make_user(3);
SELECT tests.become('service_role');
SELECT tests.eq(public.replay_unmatched_billing_events(), 1, 'the replay applies it once the profile exists');
SELECT tests.eq(pg_temp.tier(3), 'premium', 'and the customer gets the tier');
SELECT tests.eq(pg_temp.event('u1', 3, 'grant', 1) ->> 'outcome', 'duplicate', 'a later retry is a duplicate');

-- ---- transfers to somebody we don't know yet ----
RESET ROLE;
SELECT tests.make_user(n) FROM generate_series(10, 15) n;
SELECT tests.become('service_role');
CREATE FUNCTION pg_temp.anon(p TEXT) RETURNS TEXT[] LANGUAGE sql AS $$ SELECT ARRAY['$RCAnonymousID:' || p] $$;
CREATE FUNCTION pg_temp.both(p_n INTEGER, p TEXT) RETURNS TEXT[] LANGUAGE sql AS $$
    SELECT ARRAY[tests.uid('auth', p_n)::TEXT] || pg_temp.anon(p)
$$;

SELECT pg_temp.event('x1', 10, 'grant', 1, 'x-life', true);
SELECT pg_temp.event('x2', NULL, 'transfer', 2, NULL, NULL, pg_temp.anon('X'), ARRAY[tests.uid('auth', 10)::TEXT]);
SELECT tests.eq(pg_temp.tier(10), 'free', 'a transfer to an anonymous id takes the purchase from the old owner');
SELECT tests.eq((SELECT count(*) FROM public.billing_events WHERE outcome = 'unknown_user' AND app_user_ids = ARRAY['$rcanonymousid:x']),
    1::BIGINT, 'and leaves it waiting for the new one');
SELECT tests.eq(pg_temp.event('x2', NULL, 'transfer', 2, NULL, NULL, pg_temp.anon('X'), ARRAY[tests.uid('auth', 10)::TEXT]) ->> 'outcome',
    'duplicate', 'a retry of the transfer changes nothing');
SELECT tests.eq(public.replay_unmatched_billing_events(), 0, 'the hourly replay has nobody to give it to yet');
SELECT tests.eq(pg_temp.event('x3', NULL, 'transfer', 3, NULL, NULL, ARRAY[tests.uid('auth', 11)::TEXT], pg_temp.anon('X')) ->> 'tier',
    'lifetime', 'signing in transfers it to the account');
SELECT tests.eq((SELECT count(*) FROM public.billing_purchases WHERE purchase_key = 'x-life' AND is_active), 1::BIGINT, 'exactly one account owns it');
SELECT tests.eq(public.replay_unmatched_billing_events(), 0, 'and it is not credited again');
SELECT pg_temp.event('x4', NULL, 'transfer', 4, NULL, NULL, ARRAY[tests.uid('auth', 10)::TEXT], ARRAY[tests.uid('auth', 11)::TEXT]);
SELECT tests.eq(pg_temp.tier(10) || '/' || pg_temp.tier(11), 'lifetime/free', 'a purchase can come back to its first owner');

-- Linked by a later purchase event instead, after it had expired and renewed.
SELECT pg_temp.event('y1', 10, 'grant', 5, 'y-sub');
SELECT pg_temp.event('y2', NULL, 'transfer', 6, NULL, NULL, pg_temp.anon('Y'), ARRAY[tests.uid('auth', 10)::TEXT]);
SELECT pg_temp.event('y3', NULL, 'revoke', 7, 'y-sub', false, pg_temp.anon('Y'));
SELECT tests.eq(pg_temp.event('y4', NULL, 'grant', 8, 'other', false, pg_temp.both(12, 'Y')) ->> 'replayed', '3',
    'a later event brings the waiting ones along: both purchases and the expiry');
SELECT tests.eq((SELECT is_active FROM public.billing_purchases p JOIN public.users u ON u.id = p.user_id
    WHERE u.auth_id = tests.uid('auth', 12) AND purchase_key = 'y-sub'), false, 'in order, so an expired purchase stays expired');

-- From one unknown id to another, with the purchase itself arriving late.
SELECT pg_temp.event('z1', NULL, 'grant', 1, 'z-life', true, pg_temp.anon('Z1'));
SELECT pg_temp.event('z2', NULL, 'transfer', 3, NULL, NULL, pg_temp.anon('Z2'), pg_temp.anon('Z1'));
SELECT pg_temp.event('z3', NULL, 'grant', 2, 'z-late', true, pg_temp.anon('Z1'));
SELECT public.replay_unmatched_billing_events();
SELECT pg_temp.event('z4', NULL, 'grant', 9, 'z-own', false, pg_temp.both(13, 'Z1'));
SELECT tests.eq(pg_temp.tier(13), 'premium', 'the losing id does not get it back');
SELECT tests.eq(pg_temp.event('z5', NULL, 'grant', 10, 'z-sub', false, pg_temp.both(14, 'Z2')) ->> 'tier', 'lifetime', 'the receiving id does');
SELECT tests.eq((SELECT count(*) FROM public.billing_purchases WHERE purchase_key IN ('z-life', 'z-late')), 2::BIGINT, 'each purchase once');
SELECT tests.eq(pg_temp.event('z1', NULL, 'grant', 1, 'z-life', true, pg_temp.anon('Z1')) ->> 'outcome', 'duplicate', 'a retry of the first event is a duplicate');

-- An event under an id that an earlier event tied to an account.
SELECT pg_temp.event('w1', NULL, 'grant', 1, 'w-sub', false, pg_temp.both(15, 'W'));
SELECT tests.eq(pg_temp.event('w2', NULL, 'grant', 2, 'w-life', true, pg_temp.anon('W')) ->> 'tier', 'lifetime', 'a known anonymous id finds its account');

-- A transfer to an account whose profile does not exist yet.
SELECT pg_temp.event('v1', 15, 'transfer', 3, NULL, NULL, ARRAY[tests.uid('auth', 16)::TEXT], ARRAY[tests.uid('auth', 15)::TEXT]);
RESET ROLE;
SELECT tests.make_user(16);
SELECT tests.become('service_role');
SELECT tests.eq(public.replay_unmatched_billing_events(), 2, 'the hourly replay hands both purchases over once the profile exists');
SELECT tests.eq(pg_temp.tier(15) || '/' || pg_temp.tier(16), 'free/lifetime', 'to the new account only');

SELECT tests.fails($$SELECT public.apply_billing_event('{"event_id": "x"}')$$, '22023', 'an incomplete event raises, so the webhook answers 500');

SELECT tests.login(tests.uid('auth', 1));
SELECT tests.fails($$SELECT public.apply_billing_event('{}')$$, '42501', 'a client cannot submit billing events');
SELECT tests.fails($$SELECT public.replay_unmatched_billing_events()$$, '42501', 'or replay them');
SELECT tests.fails($$SELECT public.billing_request_ids('{}', 'app_user_ids')$$, '42501', 'or call the helpers');
