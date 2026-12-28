-- Defines pg_temp.schema_fingerprint(), one text line per schema object and
-- per public table's rows. Two databases (or one database before and after a
-- statement) are the same when their lines are. Used by
-- scripts/apply-migrations.sh --verify-idempotent; names only, never OIDs, so
-- an object that is dropped and created again the same way doesn't count.
--
--   psql -X -f scripts/schema-fingerprint.sql -c 'SELECT * FROM pg_temp.schema_fingerprint() ORDER BY 1'
--
-- The ledger (public.schema_migrations) is left out: the runner writes it.
CREATE OR REPLACE FUNCTION pg_temp.schema_fingerprint(p_data BOOLEAN DEFAULT true)
RETURNS SETOF TEXT
LANGUAGE plpgsql
-- Everything prints schema-qualified, whatever the caller's search_path.
SET search_path = pg_catalog
AS $fp$
DECLARE
    v_ledger OID := COALESCE(to_regclass('public.schema_migrations'), 0);
    v_table RECORD;
    v_line TEXT;
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS fp_rel ON COMMIT DROP AS SELECT 0::OID AS oid, ''::TEXT AS name, ''::TEXT AS nsp WHERE false;
    TRUNCATE fp_rel;
    INSERT INTO fp_rel
    SELECT c.oid, quote_ident(n.nspname) || '.' || quote_ident(c.relname), n.nspname
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname !~ '^pg_(toast|temp)'
      AND c.relkind IN ('r', 'p', 'v', 'm', 'S', 'f', 'c')
      AND c.oid <> v_ledger;

    RETURN QUERY
    SELECT 'schema ' || quote_ident(n.nspname) || ' owner=' || n.nspowner::regrole
        || ' acl=' || COALESCE((SELECT string_agg(a::TEXT, ',' ORDER BY a::TEXT) FROM unnest(n.nspacl) a), '')
        || ' comment=' || COALESCE(obj_description(n.oid, 'pg_namespace'), '')
    FROM pg_namespace n
    WHERE n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname !~ '^pg_(toast|temp)'

    UNION ALL
    SELECT 'rel ' || r.name || ' kind=' || c.relkind::TEXT || ' rls=' || c.relrowsecurity || '/' || c.relforcerowsecurity
        || ' owner=' || c.relowner::regrole
        || ' acl=' || COALESCE((SELECT string_agg(a::TEXT, ',' ORDER BY a::TEXT) FROM unnest(c.relacl) a), '')
        || ' options=' || COALESCE(c.reloptions::TEXT, '')
        || ' comment=' || COALESCE(obj_description(c.oid, 'pg_class'), '')
    FROM fp_rel r JOIN pg_class c ON c.oid = r.oid

    UNION ALL
    SELECT 'col ' || r.name || '.' || quote_ident(a.attname) || ' #' || a.attnum
        || ' ' || format_type(a.atttypid, a.atttypmod) || ' notnull=' || a.attnotnull
        || ' default=' || COALESCE(pg_get_expr(d.adbin, d.adrelid), '')
        || ' identity=' || a.attidentity::TEXT || a.attgenerated::TEXT
        || ' acl=' || COALESCE((SELECT string_agg(x::TEXT, ',' ORDER BY x::TEXT) FROM unnest(a.attacl) x), '')
        || ' comment=' || COALESCE(col_description(a.attrelid, a.attnum), '')
    FROM fp_rel r
    JOIN pg_attribute a ON a.attrelid = r.oid AND a.attnum > 0 AND NOT a.attisdropped
    LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum

    UNION ALL
    SELECT 'con ' || r.name || ' ' || quote_ident(k.conname) || ' ' || pg_get_constraintdef(k.oid)
        || ' valid=' || k.convalidated
    FROM fp_rel r JOIN pg_constraint k ON k.conrelid = r.oid

    UNION ALL
    SELECT 'idx ' || pg_get_indexdef(i.indexrelid) || ' valid=' || i.indisvalid
    FROM fp_rel r JOIN pg_index i ON i.indrelid = r.oid

    UNION ALL
    SELECT 'trg ' || pg_get_triggerdef(t.oid) || ' enabled=' || t.tgenabled::TEXT
    FROM fp_rel r JOIN pg_trigger t ON t.tgrelid = r.oid AND NOT t.tgisinternal

    UNION ALL
    SELECT 'pol ' || r.name || ' ' || quote_ident(p.polname) || ' cmd=' || p.polcmd::TEXT
        || ' permissive=' || p.polpermissive
        || ' roles=' || (SELECT string_agg(CASE WHEN x = 0 THEN 'public' ELSE x::regrole::TEXT END, ',' ORDER BY 1)
                         FROM unnest(p.polroles) x)
        || ' using=' || COALESCE(pg_get_expr(p.polqual, p.polrelid), '')
        || ' check=' || COALESCE(pg_get_expr(p.polwithcheck, p.polrelid), '')
    FROM fp_rel r JOIN pg_policy p ON p.polrelid = r.oid

    UNION ALL
    SELECT 'fn ' || quote_ident(n.nspname) || '.' || quote_ident(p.proname)
        || '(' || pg_get_function_identity_arguments(p.oid) || ') owner=' || p.proowner::regrole
        || ' acl=' || COALESCE((SELECT string_agg(a::TEXT, ',' ORDER BY a::TEXT) FROM unnest(p.proacl) a), '')
        || ' def=' || md5(pg_get_functiondef(p.oid))
        || ' comment=' || COALESCE(obj_description(p.oid, 'pg_proc'), '')
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname !~ '^pg_(toast|temp)'
      AND p.prokind IN ('f', 'p', 'w')

    UNION ALL
    SELECT 'type ' || quote_ident(n.nspname) || '.' || quote_ident(t.typname) || ' kind=' || t.typtype::TEXT
        || ' owner=' || t.typowner::regrole
        || ' labels=' || COALESCE((SELECT string_agg(e.enumlabel, ',' ORDER BY e.enumsortorder)
                                   FROM pg_enum e WHERE e.enumtypid = t.oid), '')
        || ' base=' || CASE WHEN t.typbasetype = 0 THEN '' ELSE format_type(t.typbasetype, t.typtypmod) END
        || ' notnull=' || t.typnotnull || ' default=' || COALESCE(t.typdefault, '')
        || ' constraints=' || COALESCE((SELECT string_agg(k.conname || ' ' || pg_get_constraintdef(k.oid), ',' ORDER BY k.conname)
                                        FROM pg_constraint k WHERE k.contypid = t.oid), '')
    FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname !~ '^pg_(toast|temp)'
      AND t.typtype IN ('e', 'd', 'r', 'm')

    UNION ALL
    SELECT 'view ' || r.name || ' ' || md5(pg_get_viewdef(r.oid))
    FROM fp_rel r JOIN pg_class c ON c.oid = r.oid AND c.relkind IN ('v', 'm')

    UNION ALL
    SELECT 'ext ' || x.extname || ' ' || x.extversion || ' schema=' || x.extnamespace::regnamespace
    FROM pg_extension x

    UNION ALL
    SELECT 'defacl ' || d.defaclrole::regrole || ' ' || COALESCE(d.defaclnamespace::regnamespace::TEXT, '*')
        || ' ' || d.defaclobjtype::TEXT || ' ' || COALESCE((SELECT string_agg(a::TEXT, ',' ORDER BY a::TEXT) FROM unnest(d.defaclacl) a), '')
    FROM pg_default_acl d;

    IF p_data THEN
        FOR v_table IN
            SELECT r.oid, r.name FROM fp_rel r JOIN pg_class c ON c.oid = r.oid
            WHERE r.nsp = 'public' AND c.relkind IN ('r', 'p') ORDER BY r.name
        LOOP
            EXECUTE format(
                'SELECT %L || '' rows='' || count(*) || '' md5='' || COALESCE(md5(string_agg(t::TEXT, E''\n'' ORDER BY t::TEXT)), '''') FROM %s t',
                'data ' || v_table.name, v_table.name)
            INTO v_line;
            RETURN NEXT v_line;
        END LOOP;
    END IF;
END;
$fp$;
