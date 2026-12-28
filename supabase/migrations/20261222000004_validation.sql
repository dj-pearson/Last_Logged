-- Limits the database enforces, matching docs/platform-contract.md and the
-- clients' input rules. A client bug or a direct REST call gets a 23514
-- check_violation instead of corrupt or unbounded data.
--
-- Safe to run more than once.

-- =============================================================================
-- REPAIR ROWS WRITTEN BEFORE THE LIMITS EXISTED
-- =============================================================================
UPDATE public.users SET display_name = left(display_name, 100)
WHERE char_length(display_name) > 100;

UPDATE public.tracker_categories SET name = COALESCE(NULLIF(btrim(left(btrim(name), 50)), ''), 'Other')
WHERE char_length(name) > 50 OR btrim(name) = '';
UPDATE public.tracker_categories SET color_hex = '#1A8A7A'
WHERE color_hex !~ '^#[0-9A-Fa-f]{6}$';
UPDATE public.tracker_categories SET icon_name = 'checkmark.circle'
WHERE char_length(icon_name) NOT BETWEEN 1 AND 100;

UPDATE public.tracker_items SET name = COALESCE(NULLIF(btrim(left(btrim(name), 100)), ''), 'Untitled')
WHERE char_length(name) > 100 OR btrim(name) = '';
UPDATE public.tracker_items SET icon_name = 'checkmark.circle'
WHERE char_length(icon_name) NOT BETWEEN 1 AND 100;
UPDATE public.tracker_items
SET reminder_interval_days = CASE WHEN reminder_interval_days < 1 THEN NULL ELSE 3650 END
WHERE reminder_interval_days NOT BETWEEN 1 AND 3650;

UPDATE public.completion_logs SET notes = left(notes, 2000) WHERE char_length(notes) > 2000;

-- Dates no calendar or app can show ('infinity', or years outside 1 to 9999).
UPDATE public.completion_logs SET created_at = now()
WHERE NOT (created_at >= '0001-01-01 00:00+00' AND created_at < '10000-01-01 00:00+00');
UPDATE public.completion_logs SET completed_at = created_at
WHERE NOT (completed_at >= '0001-01-01 00:00+00' AND completed_at < '10000-01-01 00:00+00');
UPDATE public.tracker_items SET created_at = now()
WHERE NOT (created_at >= '0001-01-01 00:00+00' AND created_at < '10000-01-01 00:00+00');
-- Derived again from the logs by the trigger on this table.
UPDATE public.tracker_items SET last_completed_at = NULL
WHERE NOT (last_completed_at >= '0001-01-01 00:00+00' AND last_completed_at < '10000-01-01 00:00+00');
UPDATE public.tracker_categories SET created_at = now()
WHERE NOT (created_at >= '0001-01-01 00:00+00' AND created_at < '10000-01-01 00:00+00');

UPDATE public.user_devices SET platform = lower(btrim(platform))
WHERE platform <> lower(btrim(platform));
UPDATE public.user_devices SET device_name = left(device_name, 200) WHERE char_length(device_name) > 200;
-- No push provider can be chosen for these. The app registers again on launch.
DELETE FROM public.user_devices
WHERE platform NOT IN ('ios', 'android') OR char_length(device_token) NOT BETWEEN 1 AND 4096;

-- =============================================================================
-- CHECK CONSTRAINTS
-- =============================================================================
DO $$
DECLARE
    v_check RECORD;
    v_sane TEXT := '%1$s >= ''0001-01-01 00:00+00'' AND %1$s < ''10000-01-01 00:00+00''';
    v_sane_created TEXT := format(v_sane, 'created_at');
    v_sane_edited TEXT := format(v_sane, 'client_updated_at');
    v_sane_completed TEXT := format(v_sane, 'completed_at');
    v_sane_last TEXT := format(v_sane, 'last_completed_at');
BEGIN
    FOR v_check IN
        SELECT * FROM (VALUES
            ('users', 'users_display_name_length', 'char_length(display_name) <= 100'),
            ('users', 'users_timezone_length', 'char_length(timezone) BETWEEN 1 AND 64'),
            ('tracker_categories', 'tracker_categories_name_length',
                'char_length(name) <= 50 AND btrim(name) <> '''''),
            ('tracker_categories', 'tracker_categories_icon_length', 'char_length(icon_name) BETWEEN 1 AND 100'),
            ('tracker_categories', 'tracker_categories_color_format', 'color_hex ~ ''^#[0-9A-Fa-f]{6}$'''),
            ('tracker_items', 'tracker_items_name_length',
                'char_length(name) <= 100 AND btrim(name) <> '''''),
            ('tracker_items', 'tracker_items_icon_length', 'char_length(icon_name) BETWEEN 1 AND 100'),
            ('tracker_items', 'tracker_items_interval_range', 'reminder_interval_days BETWEEN 1 AND 3650'),
            ('completion_logs', 'completion_logs_notes_length', 'char_length(notes) <= 2000'),
            -- Not cosmetic: interval arithmetic on 'infinity' raises an error, so
            -- one such row would stop the reminder digest for every user.
            ('tracker_categories', 'tracker_categories_dates_sane', v_sane_created || ' AND ' || v_sane_edited),
            ('tracker_items', 'tracker_items_dates_sane',
                v_sane_created || ' AND ' || v_sane_edited || ' AND ' || v_sane_last),
            ('completion_logs', 'completion_logs_dates_sane',
                v_sane_created || ' AND ' || v_sane_edited || ' AND ' || v_sane_completed),
            ('user_devices', 'user_devices_platform_known', 'platform IN (''ios'', ''android'')'),
            ('user_devices', 'user_devices_token_length', 'char_length(device_token) BETWEEN 1 AND 4096'),
            ('user_devices', 'user_devices_name_length', 'char_length(device_name) <= 200')
        ) AS c (table_name, constraint_name, expression)
    LOOP
        -- Already there: a re-run leaves it, and skips the table scan.
        CONTINUE WHEN EXISTS (
            SELECT 1 FROM pg_catalog.pg_constraint
            WHERE conrelid = pg_catalog.format('public.%I', v_check.table_name)::regclass
              AND conname = v_check.constraint_name);
        -- NOT VALID, then VALIDATE: the scan runs without blocking writers.
        EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I CHECK (%s) NOT VALID',
            v_check.table_name, v_check.constraint_name, v_check.expression);
        EXECUTE format('ALTER TABLE public.%I VALIDATE CONSTRAINT %I',
            v_check.table_name, v_check.constraint_name);
    END LOOP;
END;
$$;

-- =============================================================================
-- ROW CAPS
-- =============================================================================
-- Not plan limits (the apps handle the free plan). These are far above real use
-- and stop one account from filling the disk through the REST API. Tombstones
-- count, because they take the same space.
CREATE OR REPLACE FUNCTION public.enforce_row_cap()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_cap INTEGER := TG_ARGV[0]::INTEGER;
    v_user UUID;
    v_count BIGINT;
BEGIN
    FOR v_user IN SELECT DISTINCT user_id FROM new_rows LOOP
        EXECUTE pg_catalog.format(
            'SELECT pg_catalog.count(*) FROM (SELECT 1 FROM public.%I WHERE user_id = $1 LIMIT $2 + 1) t',
            TG_TABLE_NAME)
        INTO v_count USING v_user, v_cap;
        IF v_count > v_cap THEN
            RAISE EXCEPTION 'Account limit of % rows reached for %', v_cap, TG_TABLE_NAME
                USING ERRCODE = '23514', CONSTRAINT = TG_TABLE_NAME || '_row_cap';
        END IF;
    END LOOP;
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.enforce_row_cap() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS enforce_row_cap ON public.tracker_categories;
CREATE TRIGGER enforce_row_cap AFTER INSERT ON public.tracker_categories
    REFERENCING NEW TABLE AS new_rows
    FOR EACH STATEMENT EXECUTE FUNCTION public.enforce_row_cap(500);
DROP TRIGGER IF EXISTS enforce_row_cap ON public.tracker_items;
CREATE TRIGGER enforce_row_cap AFTER INSERT ON public.tracker_items
    REFERENCING NEW TABLE AS new_rows
    FOR EACH STATEMENT EXECUTE FUNCTION public.enforce_row_cap(5000);
DROP TRIGGER IF EXISTS enforce_row_cap ON public.completion_logs;
CREATE TRIGGER enforce_row_cap AFTER INSERT ON public.completion_logs
    REFERENCING NEW TABLE AS new_rows
    FOR EACH STATEMENT EXECUTE FUNCTION public.enforce_row_cap(200000);
