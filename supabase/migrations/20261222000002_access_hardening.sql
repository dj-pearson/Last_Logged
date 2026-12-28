-- Access rules: what the public API key can reach.
--
-- Supabase grants ALL on every public table to anon and authenticated by
-- default, so a table is private only when RLS or a REVOKE says so. This
-- migration states the grants explicitly and closes four holes:
--   * auth_rate_limits (sign-in IP addresses and lockouts) was readable and
--     writable by anyone holding the public key
--   * any user could write audit rows for any other user
--   * get_user_id() ran as its owner with the caller's search_path
--   * a tracker or log could reference another user's category or tracker
--
-- Safe to run more than once.

-- =============================================================================
-- OPERATIONAL TABLES: service role only
-- =============================================================================
ALTER TABLE public.auth_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.auth_rate_limits FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.rate_limits FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.auth_rate_limits, public.rate_limits TO service_role;

-- =============================================================================
-- CALLER'S PROFILE ID
-- =============================================================================
CREATE OR REPLACE FUNCTION public.get_user_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT id FROM public.users WHERE auth_id = (SELECT auth.uid());
$$;

-- RLS policies call it as the querying role, so authenticated needs EXECUTE.
REVOKE ALL ON FUNCTION public.get_user_id() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_user_id() TO authenticated, service_role;

ALTER FUNCTION public.update_updated_at_column() SET search_path = '';
REVOKE ALL ON FUNCTION public.update_updated_at_column() FROM PUBLIC, anon, authenticated;

-- =============================================================================
-- AUDIT LOG: owners read, only the service role writes
-- =============================================================================
DROP POLICY IF EXISTS audit_log_insert_service ON public.audit_log;
DROP POLICY IF EXISTS audit_log_select_own ON public.audit_log;
CREATE POLICY audit_log_select_own ON public.audit_log
    FOR SELECT TO authenticated
    USING (user_id = (SELECT public.get_user_id()));

REVOKE ALL ON public.audit_log FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.audit_log TO authenticated;
GRANT ALL ON public.audit_log TO service_role;

-- =============================================================================
-- SYNCED TABLES
-- =============================================================================
-- Clients select, insert and update their own rows. They have no DELETE: a
-- hard delete leaves nothing for the other devices to pull, so deletions are
-- tombstones (deleted_at). `(SELECT get_user_id())` is evaluated once per
-- statement instead of once per row.
DO $$
DECLARE
    v_table TEXT;
BEGIN
    FOREACH v_table IN ARRAY ARRAY['tracker_categories', 'tracker_items', 'completion_logs'] LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_table || '_select_own', v_table);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_table || '_insert_own', v_table);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_table || '_update_own', v_table);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_table || '_delete_own', v_table);

        -- Includes tombstones on purpose; the owner's other devices pull them.
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated
                USING (user_id = (SELECT public.get_user_id()))',
            v_table || '_select_own', v_table);
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated
                WITH CHECK (user_id = (SELECT public.get_user_id()))',
            v_table || '_insert_own', v_table);
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated
                USING (user_id = (SELECT public.get_user_id()))
                WITH CHECK (user_id = (SELECT public.get_user_id()))',
            v_table || '_update_own', v_table);

        EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', v_table);
        EXECUTE format('GRANT SELECT, INSERT, UPDATE ON public.%I TO authenticated', v_table);
        EXECUTE format('GRANT ALL ON public.%I TO service_role', v_table);
    END LOOP;
END;
$$;

-- =============================================================================
-- OWNERSHIP OF PARENT ROWS
-- =============================================================================
-- Repair first. When a second account signed in on a device, its trackers could
-- be pushed against the first account's category ids. Those trackers move to a
-- category of their own; nothing is copied from the other account.
WITH strays AS (
    SELECT DISTINCT i.user_id
    FROM public.tracker_items i
    JOIN public.tracker_categories c ON c.id = i.category_id
    WHERE c.user_id <> i.user_id
)
INSERT INTO public.tracker_categories (user_id, name, icon_name, color_hex, sort_order)
SELECT s.user_id, 'Other', 'checkmark.circle', '#1A8A7A', 100
FROM strays s
WHERE NOT EXISTS (
    SELECT 1 FROM public.tracker_categories c WHERE c.user_id = s.user_id AND c.name = 'Other'
);

UPDATE public.tracker_items i
SET category_id = (
    SELECT o.id FROM public.tracker_categories o
    WHERE o.user_id = i.user_id AND o.name = 'Other'
    ORDER BY o.created_at, o.id
    LIMIT 1
)
FROM public.tracker_categories c
WHERE c.id = i.category_id AND c.user_id <> i.user_id;

-- A log on somebody else's tracker has no tracker its owner can see, so no app
-- can display it and there is nothing to attach it to.
DELETE FROM public.completion_logs l
USING public.tracker_items i
WHERE i.id = l.tracker_item_id AND i.user_id <> l.user_id;

-- Each added only when missing, so a re-run neither rebuilds nor rescans them.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'public.tracker_categories'::regclass
                     AND conname = 'tracker_categories_user_id_id_key') THEN
        ALTER TABLE public.tracker_categories
            ADD CONSTRAINT tracker_categories_user_id_id_key UNIQUE (user_id, id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'public.tracker_items'::regclass
                     AND conname = 'tracker_items_user_id_id_key') THEN
        ALTER TABLE public.tracker_items
            ADD CONSTRAINT tracker_items_user_id_id_key UNIQUE (user_id, id);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'public.tracker_items'::regclass
                     AND conname = 'tracker_items_own_category_fkey') THEN
        ALTER TABLE public.tracker_items
            ADD CONSTRAINT tracker_items_own_category_fkey
            FOREIGN KEY (user_id, category_id)
            REFERENCES public.tracker_categories (user_id, id) ON DELETE CASCADE NOT VALID;
        ALTER TABLE public.tracker_items VALIDATE CONSTRAINT tracker_items_own_category_fkey;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'public.completion_logs'::regclass
                     AND conname = 'completion_logs_own_tracker_fkey') THEN
        ALTER TABLE public.completion_logs
            ADD CONSTRAINT completion_logs_own_tracker_fkey
            FOREIGN KEY (user_id, tracker_item_id)
            REFERENCES public.tracker_items (user_id, id) ON DELETE CASCADE NOT VALID;
        ALTER TABLE public.completion_logs VALIDATE CONSTRAINT completion_logs_own_tracker_fkey;
    END IF;
END;
$$;

-- The composite keys replace these.
ALTER TABLE public.tracker_items DROP CONSTRAINT IF EXISTS tracker_items_category_id_fkey;
ALTER TABLE public.completion_logs DROP CONSTRAINT IF EXISTS completion_logs_tracker_item_id_fkey;

-- Category deletes cascade through this column, which had no index.
CREATE INDEX IF NOT EXISTS idx_tracker_items_category ON public.tracker_items (category_id);

-- =============================================================================
-- PUSH TOKENS: written only through the two functions below
-- =============================================================================
DROP POLICY IF EXISTS user_devices_insert_own ON public.user_devices;
DROP POLICY IF EXISTS user_devices_update_own ON public.user_devices;
DROP POLICY IF EXISTS user_devices_delete_own ON public.user_devices;
DROP POLICY IF EXISTS user_devices_select_own ON public.user_devices;
CREATE POLICY user_devices_select_own ON public.user_devices
    FOR SELECT TO authenticated
    USING (user_id = (SELECT public.get_user_id()));

REVOKE ALL ON public.user_devices FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.user_devices TO authenticated;
GRANT ALL ON public.user_devices TO service_role;

-- A push token belongs to an installation, not to a person. When a second
-- account signs in on the same phone the token has to move, and a plain upsert
-- cannot do that: RLS hides the first account's row.
CREATE OR REPLACE FUNCTION public.register_device(
    p_token TEXT,
    p_platform TEXT,
    p_device_name TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_user_id UUID := public.get_user_id();
    v_token TEXT := pg_catalog.btrim(p_token);
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'No profile for the current session' USING ERRCODE = '42501';
    END IF;
    IF v_token IS NULL OR pg_catalog.length(v_token) NOT BETWEEN 1 AND 4096 THEN
        RAISE EXCEPTION 'Push token must be 1 to 4096 characters' USING ERRCODE = '22023';
    END IF;
    IF p_platform IS NULL OR p_platform NOT IN ('ios', 'android') THEN
        RAISE EXCEPTION 'Platform must be ios or android' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.user_devices AS d (user_id, device_token, platform, device_name, last_seen_at)
    VALUES (v_user_id, v_token, p_platform, pg_catalog.left(p_device_name, 200), pg_catalog.now())
    ON CONFLICT (device_token) DO UPDATE
        SET user_id = EXCLUDED.user_id,
            platform = EXCLUDED.platform,
            device_name = EXCLUDED.device_name,
            last_seen_at = EXCLUDED.last_seen_at;

    -- Reinstalls leave dead tokens behind. Twenty live devices is plenty.
    DELETE FROM public.user_devices
    WHERE user_id = v_user_id
      AND device_token <> v_token
      AND id NOT IN (
          SELECT k.id FROM public.user_devices k
          WHERE k.user_id = v_user_id AND k.device_token <> v_token
          ORDER BY k.last_seen_at DESC, k.id
          LIMIT 19
      );
END;
$$;

CREATE OR REPLACE FUNCTION public.unregister_device(p_token TEXT)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
    DELETE FROM public.user_devices
    WHERE device_token = pg_catalog.btrim(p_token)
      AND user_id = public.get_user_id();
$$;

REVOKE ALL ON FUNCTION public.register_device(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.unregister_device(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.register_device(TEXT, TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_device(TEXT) TO authenticated;
