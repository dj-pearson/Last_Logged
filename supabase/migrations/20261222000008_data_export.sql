-- Everything stored about one user, as one JSON document.
--
-- One statement, so the parts belong to the same moment, and no row limit: the
-- REST API silently cuts a table read at 1,000 rows, which is how exports used
-- to lose history. Either the whole document comes back or an error does.
--
-- Safe to run more than once.

-- 2026-07-30T14:05:09.123Z, the format both apps write.
CREATE OR REPLACE FUNCTION public.export_timestamp(p_value TIMESTAMPTZ)
RETURNS TEXT
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
    SELECT pg_catalog.to_char(p_value AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
$$;

-- Keys and schemaVersion follow the apps' own export (DataExporter.kt and
-- SettingsViewModel.swift). profile, devices, purchases and activity are extra
-- keys that only the server can fill in. Returns NULL when there is no profile.
CREATE OR REPLACE FUNCTION public.export_user_data(p_auth_id UUID)
RETURNS JSON
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT pg_catalog.json_build_object(
        'schemaVersion', 1,
        'exportedAt', public.export_timestamp(pg_catalog.now()),
        'platform', 'server',
        'profile', pg_catalog.json_build_object(
            'id', u.id,
            'email', a.email,
            'displayName', u.display_name,
            'subscriptionTier', u.subscription_tier,
            'agreedToTermsAt', public.export_timestamp(u.agreed_to_terms_at),
            'timezone', u.timezone,
            'reminderHour', u.reminder_hour,
            'remindersEnabled', u.reminders_enabled,
            'createdAt', public.export_timestamp(u.created_at)),
        'categories', COALESCE((
            SELECT pg_catalog.json_agg(pg_catalog.json_build_object(
                'id', c.id, 'name', c.name, 'iconName', c.icon_name, 'colorHex', c.color_hex,
                'sortOrder', c.sort_order, 'isDefault', c.is_default) ORDER BY c.sort_order, c.id)
            FROM public.tracker_categories c WHERE c.user_id = u.id AND c.deleted_at IS NULL), '[]'),
        'trackerItems', COALESCE((
            SELECT pg_catalog.json_agg(pg_catalog.json_build_object(
                'id', i.id, 'name', i.name, 'categoryId', i.category_id, 'iconName', i.icon_name,
                'sortOrder', i.sort_order, 'isArchived', i.is_archived,
                'createdAt', public.export_timestamp(i.created_at),
                'updatedAt', public.export_timestamp(i.client_updated_at),
                'reminderIntervalDays', i.reminder_interval_days,
                'lastCompletedAt', public.export_timestamp(i.last_completed_at)) ORDER BY i.sort_order, i.id)
            FROM public.tracker_items i WHERE i.user_id = u.id AND i.deleted_at IS NULL), '[]'),
        'completionLogs', COALESCE((
            SELECT pg_catalog.json_agg(pg_catalog.json_build_object(
                'id', l.id, 'trackerItemId', l.tracker_item_id,
                'completedAt', public.export_timestamp(l.completed_at),
                'notes', l.notes) ORDER BY l.completed_at DESC, l.id)
            FROM public.completion_logs l WHERE l.user_id = u.id AND l.deleted_at IS NULL), '[]'),
        'devices', COALESCE((
            SELECT pg_catalog.json_agg(pg_catalog.json_build_object(
                'id', d.id, 'platform', d.platform, 'deviceName', d.device_name,
                -- Enough to recognise it, too little to send a push with it.
                'pushToken', 'redacted, ends in ' || pg_catalog.right(d.device_token, 4),
                'lastSeenAt', public.export_timestamp(d.last_seen_at),
                'createdAt', public.export_timestamp(d.created_at)) ORDER BY d.created_at, d.id)
            FROM public.user_devices d WHERE d.user_id = u.id), '[]'),
        'purchases', COALESCE((
            SELECT pg_catalog.json_agg(pg_catalog.json_build_object(
                'storeTransactionId', p.purchase_key, 'isLifetime', p.is_lifetime, 'isActive', p.is_active,
                'expiresAt', public.export_timestamp(p.expires_at),
                'lastEventAt', public.export_timestamp(p.last_event_at)) ORDER BY p.last_event_at, p.purchase_key)
            FROM public.billing_purchases p WHERE p.user_id = u.id), '[]'),
        'activity', COALESCE((
            SELECT pg_catalog.json_agg(pg_catalog.json_build_object(
                'action', g.action, 'resourceType', g.resource_type, 'resourceId', g.resource_id,
                'details', g.metadata, 'createdAt', public.export_timestamp(g.created_at)) ORDER BY g.created_at, g.id)
            FROM public.audit_log g WHERE g.user_id = u.id), '[]')
    )
    FROM public.users u
    JOIN auth.users a ON a.id = u.auth_id
    WHERE u.auth_id = p_auth_id;
$$;

REVOKE ALL ON FUNCTION public.export_timestamp(TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.export_user_data(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.export_user_data(UUID) TO service_role;
