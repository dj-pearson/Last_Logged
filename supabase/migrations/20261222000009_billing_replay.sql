-- Unmatched purchases find their owner without anyone replaying them by hand.
--
-- 1. A purchase transferred to an id we do not know yet was taken from the old
--    owner and given to nobody. It now waits, like any purchase made before
--    signing in, until an event links that id to an account.
-- 2. A late event under an anonymous id is matched through an earlier event that
--    named that id together with the account.
-- 3. replay_unmatched_billing_events() is cheap enough to run every hour, which
--    the edge service does. It covers profiles created after their first event.
--
-- A login that RevenueCat does not report (an anonymous id merged into a new
-- account) is linked by the next event for that customer, at the latest by the
-- renewal. The apps do not wait for it: they read the entitlement from RevenueCat.
--
-- Safe to run more than once.

-- Lets billing_find_user() look up which account an anonymous id belongs to.
CREATE INDEX IF NOT EXISTS idx_billing_events_matched
    ON public.billing_events USING gin (app_user_ids) WHERE outcome <> 'unknown_user';

-- The ids under p_key of a request, lowercased.
CREATE OR REPLACE FUNCTION public.billing_request_ids(p_request JSONB, p_key TEXT)
RETURNS TEXT[]
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
    SELECT ARRAY(
        SELECT pg_catalog.lower(value)
        FROM pg_catalog.jsonb_array_elements_text(COALESCE(p_request -> p_key, '[]')));
$$;

-- First id in the list that is one of our auth users. Failing that, the account
-- that an earlier event named together with one of the ids: aliases are permanent
-- at RevenueCat. Transfers do not count, because they name two customers.
CREATE OR REPLACE FUNCTION public.billing_find_user(p_app_user_ids TEXT[])
RETURNS UUID
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
    SELECT COALESCE(
        (SELECT u.id
         FROM pg_catalog.unnest(public.billing_auth_ids(p_app_user_ids)) WITH ORDINALITY AS a(auth_id, position)
         JOIN public.users u ON u.auth_id = a.auth_id
         ORDER BY a.position
         LIMIT 1),
        (SELECT e.user_id
         FROM public.billing_events e
         JOIN public.users u ON u.id = e.user_id
         WHERE e.outcome <> 'unknown_user'
           AND e.app_user_ids && p_app_user_ids
           AND e.request ->> 'action' <> 'transfer'
           AND pg_catalog.lower(u.auth_id::TEXT) = ANY (e.app_user_ids)
         ORDER BY e.event_at DESC, e.event_id
         LIMIT 1)
    );
$$;

-- p_request:
--   event_id, event_type, event_at (ISO 8601), environment, product_id
--   action            grant | revoke | transfer
--   app_user_ids      ids of the customer, most specific first
--                     (for a transfer: the ids receiving the purchases)
--   transferred_from  transfer only: the ids losing them
--   purchase_key, is_lifetime, expires_at    grant and revoke only
--
-- Returns {"outcome": applied|stale|unknown_user|duplicate, "tier": ..., "replayed": n}
CREATE OR REPLACE FUNCTION public.apply_billing_event(p_request JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_event_id TEXT := p_request ->> 'event_id';
    v_event_type TEXT := p_request ->> 'event_type';
    v_event_at TIMESTAMPTZ := (p_request ->> 'event_at')::TIMESTAMPTZ;
    v_action TEXT := p_request ->> 'action';
    v_ids TEXT[] := public.billing_request_ids(p_request, 'app_user_ids');
    v_from TEXT[] := public.billing_request_ids(p_request, 'transferred_from');
    v_user UUID;
    v_losing UUID[];
    v_loser UUID;
    v_outcome TEXT;
    v_previous RECORD;
    v_applied BOOLEAN := true;
    v_replayed INTEGER := 0;
    v_pending RECORD;
    v_tier public.subscription_tier;
BEGIN
    IF v_event_id IS NULL OR v_event_type IS NULL OR v_event_at IS NULL
        OR v_action IS NULL OR v_action NOT IN ('grant', 'revoke', 'transfer')
        OR (v_action <> 'transfer' AND (p_request ->> 'purchase_key' IS NULL
            OR p_request ->> 'is_lifetime' IS NULL)) THEN
        RAISE EXCEPTION 'Incomplete billing event' USING ERRCODE = '22023';
    END IF;

    -- Claims the event id. A concurrent delivery of the same id waits here until
    -- this transaction ends, then sees the row.
    INSERT INTO public.billing_events
        (event_id, event_type, event_at, environment, product_id, app_user_ids, outcome, request)
    VALUES (v_event_id, v_event_type, v_event_at, p_request ->> 'environment',
        p_request ->> 'product_id', v_ids || v_from, 'unknown_user', p_request)
    ON CONFLICT (event_id) DO NOTHING;
    IF NOT FOUND THEN
        SELECT outcome, request INTO v_previous
        FROM public.billing_events WHERE event_id = v_event_id FOR UPDATE;
        -- An unmatched event is worth another try: the profile may exist by now.
        IF v_previous.outcome <> 'unknown_user' THEN
            RETURN pg_catalog.jsonb_build_object('outcome', 'duplicate');
        END IF;
        -- A transfer may have readdressed the stored copy since it was sent.
        p_request := v_previous.request;
        v_ids := public.billing_request_ids(p_request, 'app_user_ids');
    END IF;

    v_user := public.billing_find_user(v_ids);
    v_losing := ARRAY(
        SELECT u.id FROM public.users u
        WHERE u.auth_id = ANY (public.billing_auth_ids(v_from)) AND u.id IS DISTINCT FROM v_user);

    IF v_user IS NULL AND v_action = 'transfer' AND pg_catalog.cardinality(v_ids) > 0 THEN
        -- Nobody we know receives this. What is already waiting under the losing
        -- ids now waits under the receiving ones.
        UPDATE public.billing_events
        SET app_user_ids = v_ids,
            request = pg_catalog.jsonb_set(request, '{app_user_ids}', pg_catalog.to_jsonb(v_ids))
        WHERE outcome = 'unknown_user' AND event_id <> v_event_id
          AND request ->> 'action' <> 'transfer'
          AND app_user_ids && v_from AND event_at <= v_event_at;
    END IF;

    IF v_user IS NULL AND pg_catalog.cardinality(v_losing) = 0 THEN
        RETURN pg_catalog.jsonb_build_object('outcome', 'unknown_user');
    END IF;

    -- One event at a time per customer.
    PERFORM 1 FROM public.users
    WHERE id = v_user OR id = ANY (v_losing) ORDER BY id FOR UPDATE;

    IF v_user IS NOT NULL THEN
        -- Purchases made before the customer signed in arrived under an
        -- anonymous id. This event links that id to the account.
        FOR v_pending IN
            SELECT event_id, event_type, event_at, request FROM public.billing_events
            WHERE outcome = 'unknown_user' AND event_id <> v_event_id
              AND request ->> 'action' <> 'transfer'
              AND app_user_ids && (v_ids || v_from)
            ORDER BY event_at, event_id
            FOR UPDATE
        LOOP
            PERFORM public.billing_apply_purchase(v_user, v_pending.request, v_pending.event_at);
            UPDATE public.billing_events
            SET outcome = 'applied', user_id = v_user, processed_at = pg_catalog.now()
            WHERE event_id = v_pending.event_id;
            v_replayed := v_replayed + 1;
        END LOOP;
    END IF;

    IF v_action = 'transfer' THEN
        FOREACH v_loser IN ARRAY v_losing LOOP
            IF v_user IS NOT NULL THEN
                INSERT INTO public.billing_purchases AS p
                    (user_id, purchase_key, is_lifetime, is_active, expires_at, last_event_at)
                -- Only what they still own. Stamped with the transfer, or a
                -- transfer back would count as older than this one.
                SELECT v_user, s.purchase_key, s.is_lifetime, true, s.expires_at, v_event_at
                FROM public.billing_purchases s
                WHERE s.user_id = v_loser AND s.is_active AND s.last_event_at <= v_event_at
                ON CONFLICT (user_id, purchase_key) DO UPDATE
                    SET is_lifetime = EXCLUDED.is_lifetime, is_active = EXCLUDED.is_active,
                        expires_at = EXCLUDED.expires_at, last_event_at = EXCLUDED.last_event_at
                    WHERE p.last_event_at <= EXCLUDED.last_event_at;
            ELSIF pg_catalog.cardinality(v_ids) > 0 THEN
                -- Each purchase becomes an event waiting for its new owner. The
                -- event that links the receiving id to an account applies it, once,
                -- like a purchase made before signing in.
                INSERT INTO public.billing_events (event_id, event_type, event_at, environment,
                    product_id, app_user_ids, outcome, request)
                SELECT w.request ->> 'event_id', v_event_type, v_event_at, p_request ->> 'environment',
                    NULL, v_ids, 'unknown_user', w.request
                FROM (
                    SELECT pg_catalog.jsonb_build_object(
                        'event_id', v_event_id || ':' || s.purchase_key,
                        'event_type', v_event_type,
                        'event_at', v_event_at,
                        'environment', p_request ->> 'environment',
                        'action', 'grant',
                        'app_user_ids', v_ids,
                        'purchase_key', s.purchase_key,
                        'is_lifetime', s.is_lifetime,
                        'expires_at', s.expires_at) AS request
                    FROM public.billing_purchases s
                    WHERE s.user_id = v_loser AND s.is_active AND s.last_event_at <= v_event_at
                ) w
                ON CONFLICT (event_id) DO NOTHING;
            END IF;
            -- Kept, inactive and stamped with the transfer, so that a late retry
            -- of an older renewal cannot give the purchase back.
            UPDATE public.billing_purchases
            SET is_active = false, last_event_at = v_event_at
            WHERE user_id = v_loser AND last_event_at <= v_event_at;
            v_tier := public.billing_refresh_tier(v_loser, v_event_id, v_event_type, v_event_at);
        END LOOP;
    ELSE
        v_applied := public.billing_apply_purchase(v_user, p_request, v_event_at);
    END IF;

    IF v_user IS NOT NULL THEN
        v_tier := public.billing_refresh_tier(v_user, v_event_id, v_event_type, v_event_at);
    END IF;

    v_outcome := CASE WHEN v_applied THEN 'applied' ELSE 'stale' END;
    UPDATE public.billing_events
    SET outcome = v_outcome,
        user_id = COALESCE(v_user, v_losing[1]),
        processed_at = pg_catalog.now()
    WHERE event_id = v_event_id;

    RETURN pg_catalog.jsonb_build_object(
        'outcome', v_outcome, 'tier', v_tier, 'replayed', v_replayed);
END;
$$;

-- Applies every stored event that now matches an account. The edge service runs
-- it every hour; support can run it at any time as the service role:
--   SELECT public.replay_unmatched_billing_events();
--
-- Only events with something to match are tried, so a pile of purchases by people
-- who never sign in costs one lookup each.
CREATE OR REPLACE FUNCTION public.replay_unmatched_billing_events()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_event RECORD;
    v_count INTEGER := 0;
BEGIN
    FOR v_event IN
        SELECT e.request FROM public.billing_events e
        WHERE e.outcome = 'unknown_user'
          AND (public.billing_find_user(e.app_user_ids) IS NOT NULL
               -- A transfer between two unknown ids: something may have arrived
               -- under the losing one since.
               OR (e.request ->> 'action' = 'transfer' AND EXISTS (
                   SELECT 1 FROM public.billing_events w
                   WHERE w.outcome = 'unknown_user' AND w.request ->> 'action' <> 'transfer'
                     AND w.app_user_ids && public.billing_request_ids(e.request, 'transferred_from')
                     AND w.event_at <= e.event_at)))
        ORDER BY e.event_at, e.event_id
    LOOP
        IF public.apply_billing_event(v_event.request) ->> 'outcome' IN ('applied', 'stale') THEN
            v_count := v_count + 1;
        END IF;
    END LOOP;
    RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.billing_request_ids(JSONB, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.billing_find_user(TEXT[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.apply_billing_event(JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.replay_unmatched_billing_events() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.apply_billing_event(JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.replay_unmatched_billing_events() TO service_role;
