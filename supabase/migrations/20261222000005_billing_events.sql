-- RevenueCat events: applied once, in order, in one transaction.
--
-- RevenueCat delivers at least once, retries for about 80 minutes with the same
-- event id, and may deliver out of order. Order is therefore tracked per
-- purchase, not per user: a late lifetime purchase must still count even though
-- the old subscription's expiry was processed first.
--
-- Safe to run more than once.

CREATE TABLE IF NOT EXISTS public.billing_events (
    event_id TEXT PRIMARY KEY,
    event_type TEXT NOT NULL,
    event_at TIMESTAMPTZ NOT NULL,
    environment TEXT,
    product_id TEXT,
    -- Every App User ID the event names, lowercased. Used to find events that
    -- arrived before we knew whose they were.
    app_user_ids TEXT[] NOT NULL DEFAULT '{}',
    user_id UUID REFERENCES public.users (id) ON DELETE CASCADE,
    -- applied, stale (a newer event for the same purchase was applied first)
    -- or unknown_user (kept so it can be applied later)
    outcome TEXT NOT NULL CHECK (outcome IN ('applied', 'stale', 'unknown_user')),
    -- The normalized arguments, which is all a replay needs. The raw payload is
    -- not kept: it carries the customer's email and advertising ids.
    request JSONB NOT NULL,
    received_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    processed_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_billing_events_user ON public.billing_events (user_id);
CREATE INDEX IF NOT EXISTS idx_billing_events_received ON public.billing_events (received_at);
CREATE INDEX IF NOT EXISTS idx_billing_events_unmatched
    ON public.billing_events USING gin (app_user_ids) WHERE outcome = 'unknown_user';

-- What each customer has bought. users.subscription_tier is computed from it.
CREATE TABLE IF NOT EXISTS public.billing_purchases (
    user_id UUID NOT NULL REFERENCES public.users (id) ON DELETE CASCADE,
    -- The store's original transaction id, which is the same for every renewal.
    purchase_key TEXT NOT NULL,
    is_lifetime BOOLEAN NOT NULL,
    is_active BOOLEAN NOT NULL,
    expires_at TIMESTAMPTZ,
    last_event_at TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (user_id, purchase_key)
);

ALTER TABLE public.users ADD COLUMN IF NOT EXISTS last_billing_event_at TIMESTAMPTZ;

ALTER TABLE public.billing_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.billing_purchases ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.billing_events, public.billing_purchases FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.billing_events, public.billing_purchases TO service_role;

-- =============================================================================
-- HELPERS (internal)
-- =============================================================================
-- The ids that can be one of our auth users. Anonymous RevenueCat ids are left
-- out before the cast, and comparing uuids lets the lookups use the index.
CREATE OR REPLACE FUNCTION public.billing_auth_ids(p_app_user_ids TEXT[])
RETURNS UUID[]
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
    SELECT COALESCE(pg_catalog.array_agg(a.app_user_id::UUID ORDER BY a.position), '{}')
    FROM pg_catalog.unnest(p_app_user_ids) WITH ORDINALITY AS a(app_user_id, position)
    WHERE a.app_user_id ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$';
$$;

-- First id in the list that is one of our auth users.
-- 20261222000009_billing_replay replaces this. Created only when missing, so
-- running this file again cannot put the older version back.
DO $guard$
BEGIN
IF to_regprocedure('public.billing_find_user(text[])') IS NULL THEN
CREATE FUNCTION public.billing_find_user(p_app_user_ids TEXT[])
RETURNS UUID
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
    SELECT u.id
    FROM pg_catalog.unnest(public.billing_auth_ids(p_app_user_ids)) WITH ORDINALITY AS a(auth_id, position)
    JOIN public.users u ON u.auth_id = a.auth_id
    ORDER BY a.position
    LIMIT 1;
$$;
END IF;
END;
$guard$;

CREATE OR REPLACE FUNCTION public.billing_refresh_tier(
    p_user_id UUID, p_event_id TEXT, p_event_type TEXT, p_event_at TIMESTAMPTZ
)
RETURNS public.subscription_tier
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_old public.subscription_tier;
    v_new public.subscription_tier;
BEGIN
    SELECT CASE
        WHEN pg_catalog.bool_or(is_lifetime) THEN 'lifetime'::public.subscription_tier
        WHEN pg_catalog.count(*) > 0 THEN 'premium'::public.subscription_tier
        ELSE 'free'::public.subscription_tier
    END
    INTO v_new
    FROM public.billing_purchases
    WHERE user_id = p_user_id
      AND is_active
      -- Access ends with EXPIRATION, not with the date, because stores retry
      -- billing for up to 60 days. Past that the event is not coming (a Google
      -- Play plan change can replace a purchase without expiring the old one).
      AND (is_lifetime OR expires_at IS NULL
           OR expires_at > p_event_at - INTERVAL '60 days');

    SELECT subscription_tier INTO v_old FROM public.users WHERE id = p_user_id;
    UPDATE public.users
    SET subscription_tier = v_new,
        last_billing_event_at = GREATEST(last_billing_event_at, p_event_at)
    WHERE id = p_user_id;

    IF v_new IS DISTINCT FROM v_old THEN
        INSERT INTO public.audit_log (user_id, action, resource_type, resource_id, metadata)
        VALUES (p_user_id, 'subscription_tier_changed', 'user', p_user_id,
            pg_catalog.jsonb_build_object('from', v_old, 'to', v_new,
                'event_id', p_event_id, 'event_type', p_event_type));
    END IF;
    RETURN v_new;
END;
$$;

-- Records one grant or revoke against a purchase. False when a newer event for
-- that purchase has already been applied.
CREATE OR REPLACE FUNCTION public.billing_apply_purchase(
    p_user_id UUID, p_request JSONB, p_event_at TIMESTAMPTZ
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    INSERT INTO public.billing_purchases AS p
        (user_id, purchase_key, is_lifetime, is_active, expires_at, last_event_at)
    VALUES (
        p_user_id,
        p_request ->> 'purchase_key',
        (p_request ->> 'is_lifetime')::BOOLEAN,
        p_request ->> 'action' = 'grant',
        (p_request ->> 'expires_at')::TIMESTAMPTZ,
        p_event_at
    )
    ON CONFLICT (user_id, purchase_key) DO UPDATE
        SET is_lifetime = EXCLUDED.is_lifetime,
            is_active = EXCLUDED.is_active,
            expires_at = EXCLUDED.expires_at,
            last_event_at = EXCLUDED.last_event_at
        WHERE p.last_event_at <= EXCLUDED.last_event_at;
    RETURN FOUND;
END;
$$;

-- =============================================================================
-- ENTRY POINT
-- =============================================================================
-- p_request:
--   event_id, event_type, event_at (ISO 8601), environment, product_id
--   action            grant | revoke | transfer
--   app_user_ids      ids of the customer, most specific first
--                     (for a transfer: the ids receiving the purchases)
--   transferred_from  transfer only: the ids losing them
--   purchase_key, is_lifetime, expires_at    grant and revoke only
--
-- Returns {"outcome": applied|stale|unknown_user|duplicate, "tier": ..., "replayed": n}
-- 20261222000009_billing_replay replaces this. Created only when missing, so
-- running this file again cannot put the older version back.
DO $guard$
BEGIN
IF to_regprocedure('public.apply_billing_event(jsonb)') IS NULL THEN
CREATE FUNCTION public.apply_billing_event(p_request JSONB)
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
    v_ids TEXT[] := ARRAY(
        SELECT pg_catalog.lower(value)
        FROM pg_catalog.jsonb_array_elements_text(p_request -> 'app_user_ids'));
    v_from TEXT[] := ARRAY(
        SELECT pg_catalog.lower(value)
        FROM pg_catalog.jsonb_array_elements_text(COALESCE(p_request -> 'transferred_from', '[]')));
    v_user UUID;
    v_losing UUID[];
    v_loser UUID;
    v_outcome TEXT;
    v_previous TEXT;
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
        SELECT outcome INTO v_previous
        FROM public.billing_events WHERE event_id = v_event_id FOR UPDATE;
        -- An unmatched event is worth another try: the profile may exist by now.
        IF v_previous <> 'unknown_user' THEN
            RETURN pg_catalog.jsonb_build_object('outcome', 'duplicate');
        END IF;
    END IF;

    v_user := public.billing_find_user(v_ids);
    v_losing := ARRAY(
        SELECT u.id FROM public.users u
        WHERE u.auth_id = ANY (public.billing_auth_ids(v_from)) AND u.id IS DISTINCT FROM v_user);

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
                SELECT v_user, s.purchase_key, s.is_lifetime, s.is_active, s.expires_at, s.last_event_at
                FROM public.billing_purchases s
                WHERE s.user_id = v_loser AND s.last_event_at <= v_event_at
                ON CONFLICT (user_id, purchase_key) DO UPDATE
                    SET is_lifetime = EXCLUDED.is_lifetime, is_active = EXCLUDED.is_active,
                        expires_at = EXCLUDED.expires_at, last_event_at = EXCLUDED.last_event_at
                    WHERE p.last_event_at <= EXCLUDED.last_event_at;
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
END IF;
END;
$guard$;

-- For support: applies every stored event that now matches an account.
-- Run as the service role: SELECT public.replay_unmatched_billing_events();
-- 20261222000009_billing_replay replaces this. Created only when missing, so
-- running this file again cannot put the older version back.
DO $guard$
BEGIN
IF to_regprocedure('public.replay_unmatched_billing_events()') IS NULL THEN
CREATE FUNCTION public.replay_unmatched_billing_events()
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
        SELECT request FROM public.billing_events
        WHERE outcome = 'unknown_user' ORDER BY event_at, event_id
    LOOP
        IF public.apply_billing_event(v_event.request) ->> 'outcome' IN ('applied', 'stale') THEN
            v_count := v_count + 1;
        END IF;
    END LOOP;
    RETURN v_count;
END;
$$;
END IF;
END;
$guard$;

-- Tiers stored before this migration stay as they are until the customer's next
-- event. They were written by the apps, not by RevenueCat (every webhook was
-- rejected), so they are not turned into purchase records here.

REVOKE ALL ON FUNCTION public.billing_auth_ids(TEXT[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.billing_find_user(TEXT[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.billing_refresh_tier(UUID, TEXT, TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.billing_apply_purchase(UUID, JSONB, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.apply_billing_event(JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.replay_unmatched_billing_events() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.apply_billing_event(JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.replay_unmatched_billing_events() TO service_role;
