-- Small assertion helpers for the *.test.sql files.
CREATE SCHEMA tests;
GRANT USAGE ON SCHEMA tests TO PUBLIC;

-- Become a signed-in user until the end of the transaction or the next call.
CREATE FUNCTION tests.login(p_auth_id UUID) RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('request.jwt.claims', json_build_object('sub', p_auth_id, 'role', 'authenticated')::TEXT, true);
    PERFORM set_config('role', 'authenticated', true);
END;
$$;
CREATE FUNCTION tests.become(p_role TEXT) RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('request.jwt.claims', '', true);
    PERFORM set_config('role', p_role, true);
END;
$$;

CREATE FUNCTION tests.ok(p_value BOOLEAN, p_label TEXT) RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    IF p_value IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', p_label; END IF;
    RAISE NOTICE 'ok: %', p_label;
END;
$$;

CREATE FUNCTION tests.eq(p_actual ANYELEMENT, p_expected ANYELEMENT, p_label TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    IF p_actual IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'FAILED: % (expected %, got %)', p_label, p_expected, p_actual;
    END IF;
    RAISE NOTICE 'ok: %', p_label;
END;
$$;

-- The statement must fail, as the current role, with this SQLSTATE.
CREATE FUNCTION tests.fails(p_sql TEXT, p_sqlstate TEXT, p_label TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
    v_state TEXT;
    v_message TEXT;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    END;
    IF v_state IS NULL THEN
        RAISE EXCEPTION 'FAILED: % (statement succeeded)', p_label;
    ELSIF v_state <> p_sqlstate THEN
        RAISE EXCEPTION 'FAILED: % (expected %, got % %)', p_label, p_sqlstate, v_state, v_message;
    END IF;
    RAISE NOTICE 'ok: %', p_label;
END;
$$;

-- Rows touched by a statement, as the current role.
CREATE FUNCTION tests.rows(p_sql TEXT) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE v_count BIGINT;
BEGIN
    EXECUTE p_sql;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

-- A user with one category, one tracker and one log. All four ids share p_n.
CREATE FUNCTION tests.uid(p_kind TEXT, p_n INTEGER) RETURNS UUID LANGUAGE sql IMMUTABLE AS $$
    SELECT (md5(p_kind || p_n))::UUID
$$;
CREATE FUNCTION tests.make_user(p_n INTEGER) RETURNS UUID LANGUAGE plpgsql AS $$
DECLARE
    v_user UUID;
BEGIN
    INSERT INTO auth.users (id, email) VALUES (tests.uid('auth', p_n), 'user' || p_n || '@example.test');
    SELECT id INTO STRICT v_user FROM public.users WHERE auth_id = tests.uid('auth', p_n);
    INSERT INTO public.tracker_categories (id, user_id, name, icon_name, color_hex)
        VALUES (tests.uid('category', p_n), v_user, 'Home', 'house.fill', '#4A90D9');
    INSERT INTO public.tracker_items (id, user_id, name, category_id)
        VALUES (tests.uid('tracker', p_n), v_user, 'Filter', tests.uid('category', p_n));
    INSERT INTO public.completion_logs (id, user_id, tracker_item_id, completed_at)
        VALUES (tests.uid('log', p_n), v_user, tests.uid('tracker', p_n), '2026-01-01T00:00:00Z');
    INSERT INTO public.user_devices (user_id, device_token, platform)
        VALUES (v_user, 'token-' || p_n, 'ios');
    INSERT INTO public.audit_log (user_id, action, resource_type) VALUES (v_user, 'test', 'user');
    RETURN v_user;
END;
$$;
