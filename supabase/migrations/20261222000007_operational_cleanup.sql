-- Pruning of rows that only the service uses. User content is never touched
-- here: archived trackers stay until their owner deletes them, and deletions
-- are handled by purge_tombstones().
--
-- Safe to run more than once.

-- Deletes at most p_batch rows per table; the caller loops until every count is
-- below p_batch. What is kept, and for how long:
--   rate_limits, auth_rate_limits   until the window is over (they hold IP addresses)
--   user_devices                    180 days after the app was last opened there
--   digest_deliveries               30 days
--   billing_events                  400 days, longer than one annual renewal
CREATE OR REPLACE FUNCTION public.purge_operational_rows(p_batch INTEGER DEFAULT 1000)
RETURNS TABLE (rate_limits INTEGER, auth_rate_limits INTEGER, devices INTEGER, digests INTEGER, billing_events INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    -- SKIP LOCKED: a counter in use right now is not worth waiting for.
    DELETE FROM public.rate_limits r WHERE r.bucket_key IN (
        SELECT x.bucket_key FROM public.rate_limits x WHERE x.reset_at < pg_catalog.now()
        ORDER BY x.reset_at LIMIT p_batch FOR UPDATE SKIP LOCKED);
    GET DIAGNOSTICS rate_limits = ROW_COUNT;

    -- No longer written. Kept as a table so that an older service version can be
    -- rolled back to; drop it in a later release.
    DELETE FROM public.auth_rate_limits a WHERE a.ip_address IN (
        SELECT x.ip_address FROM public.auth_rate_limits x
        WHERE x.window_start < pg_catalog.now() - INTERVAL '1 day'
        ORDER BY x.window_start LIMIT p_batch FOR UPDATE SKIP LOCKED);
    GET DIAGNOSTICS auth_rate_limits = ROW_COUNT;

    DELETE FROM public.user_devices d WHERE d.id IN (
        SELECT x.id FROM public.user_devices x
        WHERE x.last_seen_at < pg_catalog.now() - INTERVAL '180 days'
        ORDER BY x.last_seen_at LIMIT p_batch FOR UPDATE SKIP LOCKED);
    GET DIAGNOSTICS devices = ROW_COUNT;

    DELETE FROM public.digest_deliveries d WHERE d.ctid = ANY (ARRAY(
        SELECT x.ctid FROM public.digest_deliveries x
        WHERE x.claimed_at < pg_catalog.now() - INTERVAL '30 days'
        ORDER BY x.claimed_at LIMIT p_batch FOR UPDATE SKIP LOCKED));
    GET DIAGNOSTICS digests = ROW_COUNT;

    -- A replay after this is harmless: billing_purchases keeps the order.
    DELETE FROM public.billing_events b WHERE b.event_id IN (
        SELECT x.event_id FROM public.billing_events x
        WHERE x.received_at < pg_catalog.now() - INTERVAL '400 days'
        ORDER BY x.received_at LIMIT p_batch FOR UPDATE SKIP LOCKED);
    GET DIAGNOSTICS billing_events = ROW_COUNT;

    RETURN NEXT;
END;
$$;

REVOKE ALL ON FUNCTION public.purge_operational_rows(INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_operational_rows(INTEGER) TO service_role;
