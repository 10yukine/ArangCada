-- Phone test accounts for a LOCAL Supabase only (see 2026-12-phone-test.md).
-- Never run this against the hosted project.
--
-- First make the three users admin@arangcada.test, rider@arangcada.test and
-- driver@arangcada.test with the PowerShell step in the checklist (Studio's
-- Add user can't set the display name the database needs). Then run this
-- whole file in local Studio's SQL editor. It is safe to run again.
-- The phone numbers are fake and never receive anything.

do $$
declare
  v_admin  uuid := (select id from auth.users where email = 'admin@arangcada.test');
  v_rider  uuid := (select id from auth.users where email = 'rider@arangcada.test');
  v_driver uuid := (select id from auth.users where email = 'driver@arangcada.test');
  v_zone   uuid := (select id from public.toda_zones where code = 'CAL-POB-01');
begin
  if v_admin is null or v_rider is null or v_driver is null then
    raise exception 'Make the three users in Studio first.';
  end if;
  if v_zone is null then
    raise exception 'The local seed did not run: use supabase db reset.';
  end if;

  -- Two database jobs post to the hosted project's push function. Turn them
  -- off here so a local test never reaches the hosted project. Offers and
  -- trip steps still arrive over realtime; only push notifications stop.
  alter table public.trips disable trigger trips_fcm_webhook_trigger;
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job
     where jobname = 'document-expiry-notices';
  end if;

  update public.profiles p
     set display_name = v.name, phone = v.phone, phone_verified_at = now(),
         email = v.email, email_confirmed_at = coalesce(p.email_confirmed_at, now()), role = v.role::public.user_role, status = 'active'
    from (values
      (v_admin,  'Test Admin',  '+639170000001', 'admin@arangcada.test',  'admin'),
      (v_rider,  'Test Rider',  '+639170000002', 'rider@arangcada.test',  'commuter'),
      (v_driver, 'Test Driver', '+639170000003', 'driver@arangcada.test', 'driver')
    ) v(id, name, phone, email, role)
   where p.id = v.id;

  insert into public.admin_scopes (admin_id, scope) values (v_admin, 'lgu')
  on conflict (admin_id) do update set scope = 'lgu', toda_zone_id = null;

  insert into public.driver_profiles
    (id, toda_zone_id, body_number, plate_number, license_expires_on,
     verification_status, promoted_by)
  values (v_driver, v_zone, 'T-001', 'TEST-001', current_date + 365,
          'approved', v_admin)
  on conflict (id) do update
    set verification_status = 'approved', license_expires_on = current_date + 365;

  insert into public.driver_documents
    (driver_id, document_type, storage_path, status, expires_on)
  select v_driver, required.dt, v_driver || '/' || required.dt::text || '.jpg',
         'approved', current_date + 365
    from unnest(public.driver_required_document_types()) required(dt)
  on conflict (driver_id, document_type) do update
    set status = 'approved', expires_on = current_date + 365;
end;
$$;

select p.email, p.role, s.scope, public.can_driver_go_online(p.id) as driver_ready,
       (select tgenabled = 'D' from pg_trigger where tgname = 'trips_fcm_webhook_trigger') as push_off
  from public.profiles p
  left join public.admin_scopes s on s.admin_id = p.id
 where p.email like '%@arangcada.test'
 order by p.email;

-- Optional. The local seed's TODA areas are small test rectangles around
-- Calamba Poblacion and Canlubang. If both phones will be somewhere else,
-- put your spot's latitude and longitude in the two lines marked HERE and run
-- this block: it adds a 3 km test area there and moves the test driver into it.
-- do $$
-- declare
--   v_lat double precision := 14.2100;  -- HERE: latitude
--   v_lng double precision := 121.1650; -- HERE: longitude
--   v_point geometry := st_setsrid(st_makepoint(v_lng, v_lat), 4326);
-- begin
--   insert into public.toda_zones (code, name, barangay, boundary, terminal_point)
--   values ('LOCAL-TEST', 'Local Test TODA', 'Test',
--           st_envelope(st_buffer(v_point::geography, 3000)::geometry), v_point)
--   on conflict (code) do update
--     set boundary = excluded.boundary, terminal_point = excluded.terminal_point;
--   update public.driver_profiles
--      set toda_zone_id = (select id from public.toda_zones where code = 'LOCAL-TEST')
--    where id = (select id from auth.users where email = 'driver@arangcada.test');
-- end;
-- $$;
