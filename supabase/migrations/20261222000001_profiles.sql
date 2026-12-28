-- Profiles: created by the server, tier writable only by the server.
--
-- Before this migration a client could write its own subscription_tier, only the
-- iOS app ever created a profile row, and an account that had to confirm its
-- email lost the record of having accepted the terms.
--
-- Safe to run more than once.

-- =============================================================================
-- REMINDER PREFERENCES (used by the server digest)
-- =============================================================================
ALTER TABLE public.users
    ADD COLUMN IF NOT EXISTS timezone TEXT NOT NULL DEFAULT 'UTC',
    ADD COLUMN IF NOT EXISTS reminder_hour SMALLINT NOT NULL DEFAULT 9,
    ADD COLUMN IF NOT EXISTS reminders_enabled BOOLEAN NOT NULL DEFAULT true;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'public.users'::regclass AND conname = 'users_reminder_hour_range') THEN
        ALTER TABLE public.users
            ADD CONSTRAINT users_reminder_hour_range CHECK (reminder_hour BETWEEN 0 AND 23);
    END IF;
END;
$$;

COMMENT ON COLUMN public.users.timezone IS 'IANA name, for example America/Chicago';

-- =============================================================================
-- PROFILE GUARD
-- =============================================================================
CREATE OR REPLACE FUNCTION public.guard_user_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    -- Consent is a legal record: once given it can be renewed, not erased.
    -- 'infinity' is not a date, so writing it would erase the record too.
    IF NEW.agreed_to_terms_at IS NULL OR NOT pg_catalog.isfinite(NEW.agreed_to_terms_at) THEN
        NEW.agreed_to_terms_at := OLD.agreed_to_terms_at;
    ELSE
        NEW.agreed_to_terms_at := LEAST(NEW.agreed_to_terms_at, pg_catalog.now());
    END IF;

    -- An unusable timezone would break the digest for this user later, far from
    -- the write that caused it. AT TIME ZONE raises 22023 on an unknown name.
    IF NEW.timezone IS DISTINCT FROM OLD.timezone THEN
        PERFORM pg_catalog.now() AT TIME ZONE NEW.timezone;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_user_profile ON public.users;
CREATE TRIGGER guard_user_profile
    BEFORE UPDATE ON public.users
    FOR EACH ROW EXECUTE FUNCTION public.guard_user_profile();

-- =============================================================================
-- CLIENT PRIVILEGES
-- =============================================================================
-- Clients read their own row and update five columns of it. They never insert
-- (the trigger below does) and never delete (POST /delete-account does, because
-- deleting only this row would strand the auth identity).
REVOKE ALL ON public.users FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.users TO authenticated;
GRANT UPDATE (display_name, agreed_to_terms_at, timezone, reminder_hour, reminders_enabled)
    ON public.users TO authenticated;
GRANT ALL ON public.users TO service_role;

DROP POLICY IF EXISTS users_insert_own ON public.users;
DROP POLICY IF EXISTS users_delete_own ON public.users;

DROP POLICY IF EXISTS users_select_own ON public.users;
CREATE POLICY users_select_own ON public.users
    FOR SELECT TO authenticated
    USING (auth_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS users_update_own ON public.users;
CREATE POLICY users_update_own ON public.users
    FOR UPDATE TO authenticated
    USING (auth_id = (SELECT auth.uid()))
    WITH CHECK (auth_id = (SELECT auth.uid()));

-- =============================================================================
-- PROFILE CREATION
-- =============================================================================
-- Sign-up metadata is written by the client, so it is parsed defensively: a bad
-- value must not stop somebody from creating an account.
CREATE OR REPLACE FUNCTION public.parse_terms_timestamp(p_value TEXT)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
STABLE
SET search_path = ''
SET timezone = 'UTC'
AS $$
DECLARE
    v_parsed TIMESTAMPTZ;
BEGIN
    v_parsed := p_value::TIMESTAMPTZ;
    IF v_parsed IS NULL OR NOT pg_catalog.isfinite(v_parsed) THEN
        RETURN NULL;
    END IF;
    -- A phone with a fast clock cannot have agreed in the future.
    RETURN LEAST(v_parsed, pg_catalog.now());
EXCEPTION
    WHEN data_exception THEN
        RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    INSERT INTO public.users (auth_id, display_name, agreed_to_terms_at)
    VALUES (
        NEW.id,
        -- "full_name" is what our clients send; Google sends "name" as well.
        NULLIF(pg_catalog.left(pg_catalog.btrim(
            COALESCE(NEW.raw_user_meta_data ->> 'full_name', NEW.raw_user_meta_data ->> 'name', '')
        ), 100), ''),
        public.parse_terms_timestamp(NEW.raw_user_meta_data ->> 'agreed_to_terms_at')
    )
    ON CONFLICT (auth_id) DO NOTHING;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_user_profile() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.parse_terms_timestamp(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;

-- OR REPLACE instead of DROP: `postgres` may add triggers to auth.users on
-- Supabase but does not own the table, and DROP TRIGGER needs the owner.
CREATE OR REPLACE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user();

-- =============================================================================
-- BACKFILL
-- =============================================================================
INSERT INTO public.users (auth_id, display_name, agreed_to_terms_at)
SELECT
    au.id,
    NULLIF(left(btrim(COALESCE(
        au.raw_user_meta_data ->> 'full_name', au.raw_user_meta_data ->> 'name', '')), 100), ''),
    public.parse_terms_timestamp(au.raw_user_meta_data ->> 'agreed_to_terms_at')
FROM auth.users au
WHERE NOT EXISTS (SELECT 1 FROM public.users u WHERE u.auth_id = au.id)
ON CONFLICT (auth_id) DO NOTHING;
