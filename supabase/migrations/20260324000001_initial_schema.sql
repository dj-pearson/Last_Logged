-- Last Logged MVP - Initial Supabase Schema
-- Migration: 20260324000001_initial_schema
-- Self-contained migration for Supabase PostgreSQL
--
-- Safe to run more than once, before or after the later migrations. Where a
-- later migration replaces something, this file creates the final version (or,
-- if a later one drops it, nothing), so running it again cannot undo them.

-- =============================================================================
-- EXTENSIONS
-- =============================================================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- =============================================================================
-- TYPES
-- =============================================================================
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type
                   WHERE typname = 'sync_status' AND typnamespace = 'public'::regnamespace) THEN
        CREATE TYPE public.sync_status AS ENUM ('synced', 'pending', 'conflict');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_type
                   WHERE typname = 'subscription_tier' AND typnamespace = 'public'::regnamespace) THEN
        CREATE TYPE public.subscription_tier AS ENUM ('free', 'premium', 'lifetime');
    END IF;
END;
$$;

-- =============================================================================
-- TABLES
-- =============================================================================

-- Users table
CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    auth_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
    display_name TEXT,
    subscription_tier subscription_tier NOT NULL DEFAULT 'free',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Tracker categories table
CREATE TABLE IF NOT EXISTS tracker_categories (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    icon_name TEXT NOT NULL,
    color_hex TEXT NOT NULL,
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_default BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Tracker items table (mirrors SwiftData TrackerItem model)
CREATE TABLE IF NOT EXISTS tracker_items (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    category_id UUID NOT NULL REFERENCES tracker_categories(id) ON DELETE CASCADE,
    reminder_interval_days INTEGER,
    last_completed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    sort_order INTEGER NOT NULL DEFAULT 0,
    icon_name TEXT NOT NULL DEFAULT 'checkmark.circle',
    is_archived BOOLEAN NOT NULL DEFAULT false,
    sync_status sync_status NOT NULL DEFAULT 'synced',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Completion logs table
CREATE TABLE IF NOT EXISTS completion_logs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    tracker_item_id UUID NOT NULL REFERENCES tracker_items(id) ON DELETE CASCADE,
    completed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- =============================================================================
-- INDEXES
-- =============================================================================
CREATE INDEX IF NOT EXISTS idx_tracker_items_user_archived
    ON tracker_items(user_id, is_archived);

CREATE INDEX IF NOT EXISTS idx_tracker_items_user_last_completed
    ON tracker_items(user_id, last_completed_at);

CREATE INDEX IF NOT EXISTS idx_completion_logs_tracker_completed
    ON completion_logs(tracker_item_id, completed_at DESC);

CREATE INDEX IF NOT EXISTS idx_completion_logs_user_completed
    ON completion_logs(user_id, completed_at DESC);

CREATE INDEX IF NOT EXISTS idx_tracker_categories_user
    ON tracker_categories(user_id);

-- =============================================================================
-- UPDATED_AT TRIGGER FUNCTION
-- =============================================================================
-- search_path as 20261222000002_access_hardening sets it.
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER
SET search_path = ''
AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS set_updated_at_users ON users;
CREATE TRIGGER set_updated_at_users
    BEFORE UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- tracker_categories and tracker_items get their updated_at from sync_stamp
-- (20261222000003_sync), which replaced the triggers that used to be here.

-- =============================================================================
-- ROW LEVEL SECURITY
-- =============================================================================

-- Enable RLS on all tables
ALTER TABLE users ENABLE ROW LEVEL SECURITY;
ALTER TABLE tracker_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE tracker_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE completion_logs ENABLE ROW LEVEL SECURITY;

-- The policies below are the ones 20261222000001_profiles and
-- 20261222000002_access_hardening settled on. Clients never insert or delete
-- a profile, and never hard-delete synced rows (deletions are tombstones).

-- Users: users can only access their own row
DROP POLICY IF EXISTS users_select_own ON users;
CREATE POLICY users_select_own ON users
    FOR SELECT TO authenticated
    USING (auth_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS users_update_own ON users;
CREATE POLICY users_update_own ON users
    FOR UPDATE TO authenticated
    USING (auth_id = (SELECT auth.uid()))
    WITH CHECK (auth_id = (SELECT auth.uid()));

-- The caller's profile id, as 20261222000002_access_hardening defines it.
CREATE OR REPLACE FUNCTION public.get_user_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT id FROM public.users WHERE auth_id = (SELECT auth.uid());
$$;

-- Tracker categories: users can only access their own categories
DROP POLICY IF EXISTS tracker_categories_select_own ON tracker_categories;
CREATE POLICY tracker_categories_select_own ON tracker_categories
    FOR SELECT TO authenticated
    USING (user_id = (SELECT public.get_user_id()));

DROP POLICY IF EXISTS tracker_categories_insert_own ON tracker_categories;
CREATE POLICY tracker_categories_insert_own ON tracker_categories
    FOR INSERT TO authenticated
    WITH CHECK (user_id = (SELECT public.get_user_id()));

DROP POLICY IF EXISTS tracker_categories_update_own ON tracker_categories;
CREATE POLICY tracker_categories_update_own ON tracker_categories
    FOR UPDATE TO authenticated
    USING (user_id = (SELECT public.get_user_id()))
    WITH CHECK (user_id = (SELECT public.get_user_id()));

-- Tracker items: users can only access their own items
DROP POLICY IF EXISTS tracker_items_select_own ON tracker_items;
CREATE POLICY tracker_items_select_own ON tracker_items
    FOR SELECT TO authenticated
    USING (user_id = (SELECT public.get_user_id()));

DROP POLICY IF EXISTS tracker_items_insert_own ON tracker_items;
CREATE POLICY tracker_items_insert_own ON tracker_items
    FOR INSERT TO authenticated
    WITH CHECK (user_id = (SELECT public.get_user_id()));

DROP POLICY IF EXISTS tracker_items_update_own ON tracker_items;
CREATE POLICY tracker_items_update_own ON tracker_items
    FOR UPDATE TO authenticated
    USING (user_id = (SELECT public.get_user_id()))
    WITH CHECK (user_id = (SELECT public.get_user_id()));

-- Completion logs: users can only access their own logs
DROP POLICY IF EXISTS completion_logs_select_own ON completion_logs;
CREATE POLICY completion_logs_select_own ON completion_logs
    FOR SELECT TO authenticated
    USING (user_id = (SELECT public.get_user_id()));

DROP POLICY IF EXISTS completion_logs_insert_own ON completion_logs;
CREATE POLICY completion_logs_insert_own ON completion_logs
    FOR INSERT TO authenticated
    WITH CHECK (user_id = (SELECT public.get_user_id()));

DROP POLICY IF EXISTS completion_logs_update_own ON completion_logs;
CREATE POLICY completion_logs_update_own ON completion_logs
    FOR UPDATE TO authenticated
    USING (user_id = (SELECT public.get_user_id()))
    WITH CHECK (user_id = (SELECT public.get_user_id()));
