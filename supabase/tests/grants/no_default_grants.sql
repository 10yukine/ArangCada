-- PRIVILEGE CHECK WITHOUT THE OLD DEFAULT GRANTS.
--
-- Run by:  bash scripts/run_db_tests.sh --no-default-grants
--
-- Supabase no longer grants new public tables, sequences and functions to
-- anon, authenticated and service_role by default (new projects from May 30,
-- 2026; existing projects from Oct 30, 2026). The usual test run adds those
-- defaults back in 00_bootstrap_local.sql, which hides a missing grant. This
-- file runs against a database built from the migrations with that block
-- removed, so every privilege below comes from a migration.
--
-- It checks both directions:
--   * what the apps and Edge Functions use is reachable for the role that
--     uses it (a missing grant is a "permission denied" in the app), and
--   * nothing else is: each role's full set of table privileges is pinned, so
--     a new grant has to be added here on purpose.
--
-- Tables and functions the mobile app and admin site name in code are also
-- checked by the code scan in scripts/run_db_tests.sh. The lists here cover
-- what a scan cannot see: Edge Functions' roles, column-level grants, tables
-- read inside RLS policies, storage policies and security invoker functions.
--
-- When you add a table or function the apps use, grant it in a migration and
-- add it to the matching list below.

begin;
select plan(13);

-- ---------------------------------------------------------------------------
-- 1. anon: no table privilege of any kind. Signed-out callers reach data only
--    through the security definer functions pinned in test 11.
-- ---------------------------------------------------------------------------
select is_empty(
  $$select c.relname, p.priv
      from pg_class c
     cross join unnest(array['select','insert','update','delete','truncate','references','trigger']) as p(priv)
     where c.relnamespace = 'public'::regnamespace
       and c.relkind in ('r','v','m','p')
       and c.relname <> 'spatial_ref_sys'
       and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')
       and has_table_privilege('anon', c.oid, p.priv)$$,
  'anon has no privilege on any public table or view'
);

select is_empty(
  $$select c.relname, a.attname
      from pg_class c
      join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
     where c.relnamespace = 'public'::regnamespace
       and c.relkind = 'r'
       and c.relname <> 'spatial_ref_sys'
       and has_any_column_privilege('anon', c.oid, 'select,insert,update,references')$$,
  'anon has no column-level privilege on any public table'
);

-- ---------------------------------------------------------------------------
-- 2. authenticated: the exact set of tables it may read. RLS still decides
--    which rows; this decides whether the table answers at all.
-- ---------------------------------------------------------------------------
select set_eq(
  $$select c.relname::text
      from pg_class c
     where c.relnamespace = 'public'::regnamespace
       and c.relkind = 'r'
       and c.relname <> 'spatial_ref_sys'
       and has_table_privilege('authenticated', c.oid, 'select')$$,
  array[
    'account_rule_settings',        -- admin settings page
    'admin_audit_logs',             -- admin audit log, SOS acknowledgment
    'admin_invites',                -- admin admins page
    'admin_scopes',                 -- admin scope checks
    'app_evaluation_settings',
    'commuter_strikes',             -- embedded in admin complaints
    'complaint_answers',            -- embedded in admin complaints
    'complaints',                   -- admin safety and reviews; read by the
                                    -- complaint_answers / commuter_strikes policies
    'driver_app_feedback',
    'driver_availability',          -- mobile and admin map (also streamed)
    'driver_documents',             -- mobile checklist, admin review
    'driver_document_file_cleanup', -- admin: replaced files waiting for deletion
    'retention_settings',           -- admin: record keeping periods
    'driver_feedback_obligations',
    'driver_invites',               -- admin drivers page
    'driver_profiles',              -- mobile, admin; storage policies
    'fare_class_claims',            -- mobile claim, admin claims; storage policy
    'fare_discount_brackets',
    'fare_matrix',
    'profiles',
    'push_tokens',
    'reported_trip_chats',          -- admin reports
    'sos_reports',                  -- admin safety
    'toda_zones',
    'trip_events',
    'trip_messages',                -- chat (also streamed); storage policy
    'trip_ratings',                 -- admin reviews; driver_average_ratings
    'trips'                         -- mobile and admin (also streamed); storage policies
  ],
  'authenticated can read exactly the tables the apps read'
);

-- personal_blocks is read through a column grant so the blocker id never
-- leaves the database.
select set_eq(
  $$select a.attname::text
      from pg_attribute a
     where a.attrelid = 'public.personal_blocks'::regclass and a.attnum > 0 and not a.attisdropped
       and has_column_privilege('authenticated', a.attrelid, a.attnum, 'select')$$,
  array['blocked_id', 'blocked_name', 'created_at'],
  'authenticated reads only the blocked person''s columns of personal_blocks'
);

-- ---------------------------------------------------------------------------
-- 3. authenticated: writes. Everything else goes through a function.
-- ---------------------------------------------------------------------------
select set_eq(
  $$select c.relname::text || ':' || p.priv
      from pg_class c
     cross join unnest(array['insert','update','delete','truncate','references','trigger']) as p(priv)
     where c.relnamespace = 'public'::regnamespace
       and c.relkind = 'r'
       and c.relname <> 'spatial_ref_sys'
       and has_table_privilege('authenticated', c.oid, p.priv)$$,
  array['personal_blocks:delete'],
  'authenticated may only delete its own blocks directly (table-level writes)'
);

select set_eq(
  $$select c.relname::text || '.' || a.attname
      from pg_class c
      join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
     where c.relnamespace = 'public'::regnamespace
       and c.relkind = 'r'
       and c.relname <> 'spatial_ref_sys'
       and (has_column_privilege('authenticated', c.oid, a.attnum, 'update')
         or has_column_privilege('authenticated', c.oid, a.attnum, 'insert'))$$,
  array['profiles.display_name', 'profiles.avatar_path'],
  'authenticated may only change its own name and photo directly (column-level writes)'
);

-- ---------------------------------------------------------------------------
-- 4. service_role: Edge Functions using the service role key touch only these
--    tables directly; the rest is functions (test 9).
-- ---------------------------------------------------------------------------
select set_eq(
  $$select c.relname::text || ':' || p.priv
      from pg_class c
     cross join unnest(array['select','insert','update','delete','truncate','references','trigger']) as p(priv)
     where c.relnamespace = 'public'::regnamespace
       and c.relkind = 'r'
       and c.relname <> 'spatial_ref_sys'
       and has_table_privilege('service_role', c.oid, p.priv)$$,
  array[
    'contact_email_reply_routes:insert',  -- inbound-email upsert
    'contact_email_reply_routes:select',  -- inbound-email lookup
    'contact_email_reply_routes:update',  -- upsert's merge-duplicates
    'push_tokens:select'                  -- dispatch_fcm
  ],
  'service_role has exactly the table privileges its Edge Functions use'
);

-- ---------------------------------------------------------------------------
-- 5. Functions read by RLS and storage policies run as the caller.
-- ---------------------------------------------------------------------------
select is_empty(
  $$select fn
      from unnest(array['can_send_own_driver_document','has_admin_scope','is_admin',
                        'is_verified_account','trip_counterpart_avatar_path']) as fn
     where not exists (
       select 1 from pg_proc p
        where p.pronamespace = 'public'::regnamespace and p.proname = fn
          and has_function_privilege('authenticated', p.oid, 'execute'))$$,
  'authenticated can run every function the RLS and storage policies call'
);

-- Security invoker functions the apps call read these tables as the caller.
select ok(
  has_table_privilege('authenticated', 'public.trip_ratings', 'select')
    and has_table_privilege('authenticated', 'public.trips', 'select'),
  'authenticated can read what driver_average_ratings and driver_earnings_summary read'
);

-- ---------------------------------------------------------------------------
-- 6. Edge Functions' calls, by the role each one calls with.
-- ---------------------------------------------------------------------------
select is_empty(
  $$select fn
      from unnest(array[
        'admin_activate_new_driver',        -- admin-onboard-driver
        'admin_finalize_invited_account',   -- accept-admin-invite
        'admin_invite_lookup',              -- accept-admin-invite
        'confirm_email',                    -- confirm-email
        'create_email_confirmation',        -- send-email-confirmation
        'delete_account',                   -- account-deletion
        'driver_finalize_invited_account',  -- accept-driver-invite
        'driver_invite_lookup',             -- accept-driver-invite
        'otp_consume_permit',               -- send-sms-hook
        'sms_send_permit'                   -- send-sms-hook
      ]) as fn
     where not exists (
       select 1 from pg_proc p
        where p.pronamespace = 'public'::regnamespace and p.proname = fn
          and has_function_privilege('service_role', p.oid, 'execute'))$$,
  'service_role can run every function the Edge Functions call with the service key'
);

select is_empty(
  $$select fn
      from unnest(array[
        'admin_create_driver_invite',       -- send-driver-invite
        'admin_create_invite',              -- send-admin-invite
        'admin_preview_driver_candidate',   -- admin-onboard-driver
        'consume_place_search',             -- place-search
        'is_admin'                          -- admin-onboard-driver
      ]) as fn
     where not exists (
       select 1 from pg_proc p
        where p.pronamespace = 'public'::regnamespace and p.proname = fn
          and has_function_privilege('authenticated', p.oid, 'execute'))$$,
  'authenticated can run every function the Edge Functions call with the caller''s token'
);

-- ---------------------------------------------------------------------------
-- 7. anon: the exact set of functions a signed-out caller can run.
-- ---------------------------------------------------------------------------
select set_eq(
  $$select distinct p.proname::text
      from pg_proc p
     where p.pronamespace = 'public'::regnamespace
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
       and has_function_privilege('anon', p.oid, 'execute')$$,
  array[
    'admin_invite_lookup',            -- invite page before sign-in
    'driver_invite_lookup',           -- invite page before sign-in
    'get_mobile_settings',            -- mobile app start
    'ride_share_view',                -- tracking page
    -- Pure helpers with no table access:
    'compute_fare', 'driver_required_document_types', 'fare_chargeable_km',
    'fare_km_increments', 'mask_name', 'normalize_ph_mobile', 'otp_phone_hash',
    -- Trigger function; cannot be called directly:
    'guard_profiles_privileged_columns'
  ],
  'anon can run exactly the functions meant for signed-out callers'
);

-- ---------------------------------------------------------------------------
-- 8. Sequences: no role uses one directly (inserts run as the owner inside
--    security definer functions).
-- ---------------------------------------------------------------------------
select is_empty(
  $$select c.relname, r.rolname
      from pg_class c
     cross join (values ('anon'), ('authenticated')) as r(rolname)
     where c.relnamespace = 'public'::regnamespace and c.relkind = 'S'
       and has_sequence_privilege(r.rolname, c.oid, 'usage,update')$$,
  'anon and authenticated cannot use any public sequence'
);

select * from finish();
rollback;
