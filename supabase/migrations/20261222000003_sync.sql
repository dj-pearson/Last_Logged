-- Sync: edit time, change cursor and tombstones on all three synced tables.
-- The rules are in docs/platform-contract.md, section "Sync".
--
-- Safe to run more than once.

ALTER TABLE public.tracker_categories
    ADD COLUMN IF NOT EXISTS client_updated_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;
ALTER TABLE public.tracker_items
    ADD COLUMN IF NOT EXISTS client_updated_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;
ALTER TABLE public.completion_logs
    ADD COLUMN IF NOT EXISTS client_updated_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ;

-- The old trigger would overwrite updated_at during the backfill.
DROP TRIGGER IF EXISTS set_updated_at_tracker_categories ON public.tracker_categories;
DROP TRIGGER IF EXISTS set_updated_at_tracker_items ON public.tracker_items;

UPDATE public.tracker_categories SET client_updated_at = updated_at WHERE client_updated_at IS NULL;
UPDATE public.tracker_items SET client_updated_at = updated_at WHERE client_updated_at IS NULL;
UPDATE public.completion_logs SET client_updated_at = created_at WHERE client_updated_at IS NULL;
UPDATE public.completion_logs SET updated_at = created_at WHERE updated_at IS NULL;

ALTER TABLE public.tracker_categories
    ALTER COLUMN client_updated_at SET DEFAULT now(), ALTER COLUMN client_updated_at SET NOT NULL;
ALTER TABLE public.tracker_items
    ALTER COLUMN client_updated_at SET DEFAULT now(), ALTER COLUMN client_updated_at SET NOT NULL;
ALTER TABLE public.completion_logs
    ALTER COLUMN client_updated_at SET DEFAULT now(), ALTER COLUMN client_updated_at SET NOT NULL,
    ALTER COLUMN updated_at SET DEFAULT now(), ALTER COLUMN updated_at SET NOT NULL;

-- =============================================================================
-- STAMP AND CONFLICT RULE
-- =============================================================================
CREATE OR REPLACE FUNCTION public.sync_stamp()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    -- Not now(): that is the transaction start, so every row of a batch would
    -- share one cursor value.
    v_now TIMESTAMPTZ := pg_catalog.clock_timestamp();
BEGIN
    -- A device with a fast clock must not stamp an edit that beats everybody
    -- else's until the calendar catches up.
    NEW.client_updated_at := LEAST(COALESCE(NEW.client_updated_at, v_now), v_now);

    IF TG_OP = 'UPDATE' THEN
        -- Last edit wins. Dropping the row (rather than raising) lets the rest
        -- of the batch through; the client gets the winning row on its next pull.
        IF NEW.client_updated_at < OLD.client_updated_at THEN
            RETURN NULL;
        END IF;
        IF NEW.deleted_at IS NOT NULL THEN
            NEW.deleted_at := COALESCE(OLD.deleted_at, v_now);
        END IF;
    ELSIF NEW.deleted_at IS NOT NULL THEN
        NEW.deleted_at := v_now;
    END IF;
    -- deleted_at is server time because retention is counted from it: a phone
    -- set to 1970 would otherwise have its tombstone purged before any other
    -- device saw it.

    NEW.updated_at := v_now;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sync_stamp ON public.tracker_categories;
CREATE TRIGGER sync_stamp BEFORE INSERT OR UPDATE ON public.tracker_categories
    FOR EACH ROW EXECUTE FUNCTION public.sync_stamp();
DROP TRIGGER IF EXISTS sync_stamp ON public.tracker_items;
CREATE TRIGGER sync_stamp BEFORE INSERT OR UPDATE ON public.tracker_items
    FOR EACH ROW EXECUTE FUNCTION public.sync_stamp();
DROP TRIGGER IF EXISTS sync_stamp ON public.completion_logs;
CREATE TRIGGER sync_stamp BEFORE INSERT OR UPDATE ON public.completion_logs
    FOR EACH ROW EXECUTE FUNCTION public.sync_stamp();

-- =============================================================================
-- INDEXES
-- =============================================================================
CREATE INDEX IF NOT EXISTS idx_tracker_categories_sync
    ON public.tracker_categories (user_id, updated_at, id);
CREATE INDEX IF NOT EXISTS idx_tracker_items_sync
    ON public.tracker_items (user_id, updated_at, id);
CREATE INDEX IF NOT EXISTS idx_completion_logs_sync
    ON public.completion_logs (user_id, updated_at, id);
CREATE INDEX IF NOT EXISTS idx_completion_logs_live
    ON public.completion_logs (tracker_item_id, completed_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_tracker_categories_tombstones
    ON public.tracker_categories (deleted_at) WHERE deleted_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_tracker_items_tombstones
    ON public.tracker_items (deleted_at) WHERE deleted_at IS NOT NULL;
-- Almost every value in the old one is null.
DROP INDEX IF EXISTS public.idx_completion_logs_deleted_at;
CREATE INDEX IF NOT EXISTS idx_completion_logs_tombstones
    ON public.completion_logs (deleted_at) WHERE deleted_at IS NOT NULL;

-- =============================================================================
-- last_completed_at IS DERIVED
-- =============================================================================
-- It is the greatest completed_at of the tracker's live logs. Two devices
-- editing one tracker (a rename on one, a new log on the other) would otherwise
-- overwrite it with whichever copy arrived last.
CREATE OR REPLACE FUNCTION public.derive_last_completed()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    SELECT pg_catalog.max(l.completed_at) INTO NEW.last_completed_at
    FROM public.completion_logs l
    WHERE l.tracker_item_id = NEW.id AND l.deleted_at IS NULL;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS derive_last_completed ON public.tracker_items;
CREATE TRIGGER derive_last_completed BEFORE INSERT OR UPDATE ON public.tracker_items
    FOR EACH ROW EXECUTE FUNCTION public.derive_last_completed();

CREATE OR REPLACE FUNCTION public.refresh_last_completed()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_items UUID[];
BEGIN
    IF TG_OP = 'UPDATE' THEN
        SELECT pg_catalog.array_agg(DISTINCT t.id) INTO v_items
        FROM (SELECT tracker_item_id AS id FROM new_logs
              UNION SELECT tracker_item_id FROM old_logs) t;
    ELSE
        SELECT pg_catalog.array_agg(DISTINCT tracker_item_id) INTO v_items FROM new_logs;
    END IF;
    IF v_items IS NULL THEN
        RETURN NULL;
    END IF;

    -- Lock before reading, so two devices logging the same tracker at once
    -- cannot each compute the maximum without the other's log.
    PERFORM 1 FROM public.tracker_items
    WHERE id = ANY (v_items) ORDER BY id FOR NO KEY UPDATE;

    -- client_updated_at stays put: this is not a user edit of the tracker.
    UPDATE public.tracker_items i
    SET last_completed_at = m.latest
    FROM (
        SELECT t.id, (
            SELECT pg_catalog.max(l.completed_at) FROM public.completion_logs l
            WHERE l.tracker_item_id = t.id AND l.deleted_at IS NULL
        ) AS latest
        FROM pg_catalog.unnest(v_items) AS t(id)
    ) m
    WHERE i.id = m.id AND i.last_completed_at IS DISTINCT FROM m.latest;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS refresh_last_completed_insert ON public.completion_logs;
CREATE TRIGGER refresh_last_completed_insert AFTER INSERT ON public.completion_logs
    REFERENCING NEW TABLE AS new_logs
    FOR EACH STATEMENT EXECUTE FUNCTION public.refresh_last_completed();
DROP TRIGGER IF EXISTS refresh_last_completed_update ON public.completion_logs;
CREATE TRIGGER refresh_last_completed_update AFTER UPDATE ON public.completion_logs
    REFERENCING OLD TABLE AS old_logs NEW TABLE AS new_logs
    FOR EACH STATEMENT EXECUTE FUNCTION public.refresh_last_completed();

-- Bring existing rows in line. Trackers without a log on the server are left
-- alone: early Android builds uploaded the date but not the logs behind it.
UPDATE public.tracker_items i
SET last_completed_at = m.latest
FROM (
    SELECT tracker_item_id, max(completed_at) AS latest
    FROM public.completion_logs
    WHERE deleted_at IS NULL
    GROUP BY tracker_item_id
) m
WHERE m.tracker_item_id = i.id AND i.last_completed_at IS DISTINCT FROM m.latest;

-- =============================================================================
-- TOMBSTONE PURGE (service role, weekly cleanup job)
-- =============================================================================
-- Deletes at most p_batch rows per table and says how many, so the caller can
-- loop in short transactions. A category goes only once nothing refers to it:
-- the foreign key cascades, and a live tracker must not vanish with it.
CREATE OR REPLACE FUNCTION public.purge_tombstones(
    p_retention_days INTEGER DEFAULT 90,
    p_batch INTEGER DEFAULT 1000
)
RETURNS TABLE (logs INTEGER, trackers INTEGER, categories INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_cutoff TIMESTAMPTZ := pg_catalog.now() - pg_catalog.make_interval(days => p_retention_days);
BEGIN
    IF p_retention_days IS NULL OR p_retention_days < 30 THEN
        RAISE EXCEPTION 'Tombstones are kept at least 30 days so offline devices can see them'
            USING ERRCODE = '22023';
    END IF;

    DELETE FROM public.completion_logs WHERE id IN (
        SELECT l.id FROM public.completion_logs l WHERE l.deleted_at < v_cutoff
        ORDER BY l.deleted_at LIMIT p_batch);
    GET DIAGNOSTICS logs = ROW_COUNT;

    DELETE FROM public.tracker_items WHERE id IN (
        SELECT i.id FROM public.tracker_items i WHERE i.deleted_at < v_cutoff
        ORDER BY i.deleted_at LIMIT p_batch);
    GET DIAGNOSTICS trackers = ROW_COUNT;

    DELETE FROM public.tracker_categories WHERE id IN (
        SELECT c.id FROM public.tracker_categories c
        WHERE c.deleted_at < v_cutoff
          AND NOT EXISTS (SELECT 1 FROM public.tracker_items i WHERE i.category_id = c.id)
        ORDER BY c.deleted_at LIMIT p_batch);
    GET DIAGNOSTICS categories = ROW_COUNT;

    RETURN NEXT;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_stamp() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.derive_last_completed() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.refresh_last_completed() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.purge_tombstones(INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_tombstones(INTEGER, INTEGER) TO service_role;
