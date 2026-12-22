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

SELECT tests.fails($$SELECT public.apply_billing_event('{"event_id": "x"}')$$, '22023', 'an incomplete event raises, so the webhook answers 500');

SELECT tests.login(tests.uid('auth', 1));
SELECT tests.fails($$SELECT public.apply_billing_event('{}')$$, '42501', 'a client cannot submit billing events');
SELECT tests.fails($$SELECT public.replay_unmatched_billing_events()$$, '42501', 'or replay them');
