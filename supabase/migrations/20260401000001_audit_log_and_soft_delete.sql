-- Last Logged - Audit Log & Soft Delete Migration
-- Migration: 20260401000001_audit_log_and_soft_delete
-- Adds audit_log table and soft delete (deleted_at) to completion_logs
--
-- Safe to run more than once. The policy is the one 20261222000002_access_hardening
-- settled on: owners read their entries, only the service role writes (it
-- bypasses RLS, so it needs no policy).

-- =============================================================================
-- AUDIT LOG TABLE
-- =============================================================================
CREATE TABLE IF NOT EXISTS audit_log (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    action TEXT NOT NULL,
    resource_type TEXT NOT NULL,
    resource_id UUID,
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_audit_log_user_created
    ON audit_log(user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_audit_log_resource
    ON audit_log(resource_type, resource_id);

-- Enable RLS on audit_log
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;

-- Users can only read their own audit entries
DROP POLICY IF EXISTS audit_log_select_own ON audit_log;
CREATE POLICY audit_log_select_own ON audit_log
    FOR SELECT TO authenticated
    USING (user_id = (SELECT public.get_user_id()));

-- =============================================================================
-- SOFT DELETE ON COMPLETION_LOGS
-- =============================================================================

-- Add deleted_at column for soft delete. Indexed, and visible to the owner's
-- other devices, from 20261222000003_sync on.
ALTER TABLE completion_logs
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ DEFAULT NULL;
