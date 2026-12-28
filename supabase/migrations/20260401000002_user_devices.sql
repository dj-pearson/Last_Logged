-- Last Logged - User Devices Table for Multi-Device Push
-- Migration: 20260401000002_user_devices
-- Separates device tokens from users table for multi-device support
--
-- Safe to run more than once.

-- =============================================================================
-- USER_DEVICES TABLE
-- =============================================================================
CREATE TABLE IF NOT EXISTS user_devices (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_token TEXT NOT NULL,
    device_name TEXT,
    platform TEXT NOT NULL DEFAULT 'ios',
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE(device_token)
);

CREATE INDEX IF NOT EXISTS idx_user_devices_user_id
    ON user_devices(user_id);

CREATE INDEX IF NOT EXISTS idx_user_devices_last_seen
    ON user_devices(last_seen_at);

-- =============================================================================
-- ROW LEVEL SECURITY
-- =============================================================================
ALTER TABLE user_devices ENABLE ROW LEVEL SECURITY;

-- Users can read their own device entries. They write them only through
-- register_device() and unregister_device() (20261222000002_access_hardening).
DROP POLICY IF EXISTS user_devices_select_own ON user_devices;
CREATE POLICY user_devices_select_own ON user_devices
    FOR SELECT TO authenticated
    USING (user_id = (SELECT public.get_user_id()));
