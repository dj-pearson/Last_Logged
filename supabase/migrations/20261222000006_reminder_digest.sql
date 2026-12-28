-- Reminder digest: who is due one right now, claimed at most once per local day.
--
-- Safe to run more than once.

-- =============================================================================
-- THE DUE RULE
-- =============================================================================
-- The one server-side definition, from docs/platform-contract.md: due when
-- whole days elapsed >= interval. A tracker with a reminder that was never
-- logged is due, as in both apps. A tracker without a reminder never is.
CREATE OR REPLACE FUNCTION public.is_tracker_due(
    p_last_completed_at TIMESTAMPTZ, p_interval_days INTEGER, p_now TIMESTAMPTZ
)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
    SELECT p_interval_days IS NOT NULL AND (
        p_last_completed_at IS NULL
        OR pg_catalog.floor(EXTRACT(EPOCH FROM p_now - p_last_completed_at) / 86400) >= p_interval_days
    );
$$;

-- =============================================================================
-- CLAIMS
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.digest_deliveries (
    user_id UUID NOT NULL REFERENCES public.users (id) ON DELETE CASCADE,
    -- The date where the user is, so the key means "once per local day".
    local_date DATE NOT NULL,
    claimed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, local_date)
);
CREATE INDEX IF NOT EXISTS idx_digest_deliveries_claimed ON public.digest_deliveries (claimed_at);

ALTER TABLE public.digest_deliveries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.digest_deliveries FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.digest_deliveries TO service_role;

-- The APNs host that last accepted this token. APNs answers BadDeviceToken both
-- for a dead token and for a sandbox token sent to production, so the token may
-- be deleted only when it is known to have worked on the host that refuses it.
ALTER TABLE public.user_devices ADD COLUMN IF NOT EXISTS apns_environment TEXT;
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'public.user_devices'::regclass
                     AND conname = 'user_devices_apns_environment_known') THEN
        ALTER TABLE public.user_devices ADD CONSTRAINT user_devices_apns_environment_known
            CHECK (apns_environment IN ('production', 'sandbox'));
    END IF;
END;
$$;

-- Claims up to p_limit users and returns what to send them. Call it until it
-- returns nothing. The claim is written before anything is sent: after a crash
-- a digest may be missing for a day, but it is never doubled.
--
-- "Now" is the user's reminder hour or the one after it. The second hour covers
-- a missed run, and the day in spring when the reminder hour does not exist.
-- The day in autumn when it happens twice is covered by the key.
CREATE OR REPLACE FUNCTION public.claim_reminder_digests(
    p_limit INTEGER DEFAULT 50,
    p_now TIMESTAMPTZ DEFAULT now()
)
RETURNS TABLE (user_id UUID, overdue_count INTEGER, top_items JSONB, devices JSONB)
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
    WITH clock AS (
        SELECT u.id, p_now AT TIME ZONE u.timezone AS local_now, u.reminder_hour
        FROM public.users u
        WHERE u.reminders_enabled
    ),
    in_hour AS (
        SELECT c.id, c.local_now::DATE AS local_date
        FROM clock c
        WHERE EXTRACT(HOUR FROM c.local_now) IN (c.reminder_hour, c.reminder_hour + 1)
          AND NOT EXISTS (
              SELECT 1 FROM public.digest_deliveries d
              WHERE d.user_id = c.id AND d.local_date = c.local_now::DATE)
          -- The app refreshes last_seen_at on launch.
          AND EXISTS (
              SELECT 1 FROM public.user_devices v
              WHERE v.user_id = c.id AND v.last_seen_at > p_now - INTERVAL '90 days')
    ),
    reminders AS (
        SELECT h.id AS owner_id, i.name, i.id,
            public.is_tracker_due(i.last_completed_at, i.reminder_interval_days, p_now) AS is_due,
            pg_catalog.floor(EXTRACT(EPOCH FROM p_now - i.last_completed_at) / 86400)::INTEGER AS days,
            -- The apps order by elapsed / interval, never logged first.
            EXTRACT(EPOCH FROM p_now - i.last_completed_at) / i.reminder_interval_days AS ratio
        FROM in_hour h
        JOIN public.tracker_items i ON i.user_id = h.id
        JOIN public.tracker_categories c ON c.id = i.category_id
        WHERE NOT i.is_archived AND i.deleted_at IS NULL AND c.deleted_at IS NULL
          AND i.reminder_interval_days IS NOT NULL
    ),
    eligible AS (
        -- iOS holds 64 local notifications. Up to there the app reminds by itself.
        SELECT r.owner_id, pg_catalog.count(*) FILTER (WHERE r.is_due)::INTEGER AS due
        FROM reminders r
        GROUP BY r.owner_id
        HAVING pg_catalog.count(*) > 64 AND pg_catalog.bool_or(r.is_due)
        ORDER BY r.owner_id
        LIMIT p_limit
    ),
    claimed AS (
        INSERT INTO public.digest_deliveries AS d (user_id, local_date)
        SELECT h.id, h.local_date FROM in_hour h JOIN eligible e ON e.owner_id = h.id
        ORDER BY h.id
        ON CONFLICT DO NOTHING
        RETURNING d.user_id
    )
    SELECT k.user_id, e.due,
        (SELECT pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object('name', t.name, 'days', t.days) ORDER BY t.ratio DESC NULLS FIRST, t.id)
         FROM (SELECT r.name, r.days, r.ratio, r.id FROM reminders r
               WHERE r.owner_id = k.user_id AND r.is_due
               ORDER BY r.ratio DESC NULLS FIRST, r.id LIMIT 5) t),
        (SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
                    'id', v.id, 'token', v.device_token, 'platform', v.platform,
                    'apns_environment', v.apns_environment))
         FROM public.user_devices v
         WHERE v.user_id = k.user_id AND v.last_seen_at > p_now - INTERVAL '90 days')
    FROM claimed k
    JOIN eligible e ON e.owner_id = k.user_id;
$$;

REVOKE ALL ON FUNCTION public.is_tracker_due(TIMESTAMPTZ, INTEGER, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_reminder_digests(INTEGER, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_tracker_due(TIMESTAMPTZ, INTEGER, TIMESTAMPTZ) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_reminder_digests(INTEGER, TIMESTAMPTZ) TO service_role;
