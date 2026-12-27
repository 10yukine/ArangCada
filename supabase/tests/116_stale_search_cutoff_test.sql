-- 20261227100000: retry_dispatch closes a search still open after 15 minutes,
-- and the staged search before it (1 km, then 3 km after 180 s, then give up)
-- is unchanged. Geometry as in 67_staged_dispatch_radius_test.sql:
--   pickup 14.2150, 121.1650; NEAR ~111 m; MID ~2 km; FAR ~4 km.
begin;
select plan(19);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000001161a1', 'ss-rider@example.test',
   '{"display_name":"SS Rider","mobile_number":"+639170011601"}'::jsonb),
  ('00000000-0000-0000-0000-0000001161b1', 'ss-near@example.test',
   '{"display_name":"SS Near","mobile_number":"+639170011602"}'::jsonb),
  ('00000000-0000-0000-0000-0000001161b2', 'ss-mid@example.test',
   '{"display_name":"SS Mid","mobile_number":"+639170011603"}'::jsonb),
  ('00000000-0000-0000-0000-0000001161b3', 'ss-far@example.test',
   '{"display_name":"SS Far","mobile_number":"+639170011604"}'::jsonb);

insert into public.profiles (id, role, display_name, phone, email, status) values
  ('00000000-0000-0000-0000-0000001161a1', 'commuter', 'SS Rider', '+639170011601', 'ss-rider@example.test', 'active'),
  ('00000000-0000-0000-0000-0000001161b1', 'driver', 'SS Near', '+639170011602', 'ss-near@example.test', 'active'),
  ('00000000-0000-0000-0000-0000001161b2', 'driver', 'SS Mid', '+639170011603', 'ss-mid@example.test', 'active'),
  ('00000000-0000-0000-0000-0000001161b3', 'driver', 'SS Far', '+639170011604', 'ss-far@example.test', 'active')
on conflict (id) do update
  set role = excluded.role, status = excluded.status, phone = excluded.phone;
update public.profiles set phone_verified_at = now()
 where id::text like '%-0000001161__';

insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select d, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000001161a1', 'approved'
  from unnest(array[
    '00000000-0000-0000-0000-0000001161b1',
    '00000000-0000-0000-0000-0000001161b2',
    '00000000-0000-0000-0000-0000001161b3']::uuid[]) d
on conflict (id) do nothing;
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select d.id, required.dt, 'test/' || required.dt::text, 'approved'
  from public.driver_profiles d
 cross join unnest(public.driver_required_document_types()) required(dt)
 where d.id::text like '%-0000001161__';

insert into public.driver_availability
  (driver_id, toda_zone_id, is_online, latitude, longitude)
select d, (select id from public.toda_zones where code = 'CAL-POB-01'), false, lat, 121.1650
  from (values
    ('00000000-0000-0000-0000-0000001161b1'::uuid, 14.2160),
    ('00000000-0000-0000-0000-0000001161b2'::uuid, 14.2331),
    ('00000000-0000-0000-0000-0000001161b3'::uuid, 14.2512)) v(d, lat)
on conflict (driver_id) do update
  set is_online = false, latitude = excluded.latitude, longitude = excluded.longitude;

-- Only this one driver is online and fresh.
create function pg_temp.ss_online(p_driver uuid) returns void language sql as $$
  update public.driver_availability
     set is_online = (driver_id = p_driver), last_seen_at = now(), updated_at = now()
   where driver_id::text like '%-0000001161__';
$$;
-- Books as the rider, then moves the request back by p_age.
create function pg_temp.ss_book(p_key text, p_age interval) returns uuid
language plpgsql as $$
declare v_id uuid;
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000001161a1', true);
  perform public.request_ride(14.2150, 121.1650, 14.2200, 121.1700,
                              'Pickup', 'Destination', p_key);
  perform set_config('role', 'postgres', true);
  select id into v_id from public.trips where idempotency_key = p_key;
  update public.trips set requested_at = now() - p_age where id = v_id;
  return v_id;
end;
$$;
create function pg_temp.ss_retry(p_id uuid) returns public.trips
language plpgsql as $$
declare v_trip public.trips;
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000001161a1', true);
  select * into v_trip from public.retry_dispatch(p_id);
  perform set_config('role', 'postgres', true);
  return v_trip;
end;
$$;
-- Ends a test trip without leaving a feedback obligation behind.
create function pg_temp.ss_end(p_id uuid) returns void language sql as $$
  update public.trips set status = 'cancelled_by_rider' where id = p_id;
$$;

select is((select give_up_after_seconds from public.dispatch_settings where id), 900,
  'searches give up after 15 minutes by default');
select is(public.dispatch_give_up_at('2026-12-27 08:00:00+08'),
  '2026-12-27 08:15:00+08'::timestamptz, 'the cutoff is 15 minutes after the request');

-- 1 km before 180 seconds.
select pg_temp.ss_online('00000000-0000-0000-0000-0000001161b1');
create temporary table ss_trip as select pg_temp.ss_book('ss-1', interval '0') id;
select is((select driver_id from public.trips where id = (select id from ss_trip)),
  '00000000-0000-0000-0000-0000001161b1'::uuid,
  'a driver within 1 km is matched at once');
select pg_temp.ss_end((select id from ss_trip));

-- 3 km after 180 seconds, at 4, 14 minutes.
select pg_temp.ss_online('00000000-0000-0000-0000-0000001161b2');
update ss_trip set id = pg_temp.ss_book('ss-2', interval '0');
select is((select status::text from public.trips where id = (select id from ss_trip)),
  'searching_driver', 'a driver 2 km away is not matched on the first pass');
update public.trips set requested_at = now() - interval '4 minutes'
 where id = (select id from ss_trip);
select is((pg_temp.ss_retry((select id from ss_trip))).driver_id,
  '00000000-0000-0000-0000-0000001161b2'::uuid,
  'after 180 seconds the wide search matches the 2 km driver');
select pg_temp.ss_end((select id from ss_trip));

select pg_temp.ss_online('00000000-0000-0000-0000-0000001161b2');
update ss_trip set id = pg_temp.ss_book('ss-3', interval '14 minutes');
select is((pg_temp.ss_retry((select id from ss_trip))).driver_id,
  '00000000-0000-0000-0000-0000001161b2'::uuid,
  'a search reopened at 14 minutes still gets a driver');
select pg_temp.ss_end((select id from ss_trip));

-- Giving up at 3 km is unchanged.
select pg_temp.ss_online('00000000-0000-0000-0000-0000001161b3');
update ss_trip set id = pg_temp.ss_book('ss-4', interval '4 minutes');
select is((pg_temp.ss_retry((select id from ss_trip))).status::text,
  'no_driver_available', 'nobody within 3 km still ends the search');
select is((select metadata->>'radius_m' from public.trip_events
            where trip_id = (select id from ss_trip)
              and event_type = 'ride.no_driver_available'), '3000',
  'and it records the wide radius, as before');

-- 16 minutes: closed with no driver, even though one is in range.
select pg_temp.ss_online('00000000-0000-0000-0000-0000001161b2');
update ss_trip set id = pg_temp.ss_book('ss-5', interval '16 minutes');
select is((pg_temp.ss_retry((select id from ss_trip))).status::text,
  'no_driver_available', 'a search reopened at 16 minutes closes');
select is((select driver_id from public.trips where id = (select id from ss_trip)),
  null::uuid, 'no driver is assigned to it');
select is((select is_online from public.driver_availability
            where driver_id = '00000000-0000-0000-0000-0000001161b2'), true,
  'the driver in range stays free for other riders');
select is((select metadata->>'reason' from public.trip_events
            where trip_id = (select id from ss_trip)
              and event_type = 'ride.no_driver_available'), 'search_too_old',
  'the event says why it closed');
select is((pg_temp.ss_retry((select id from ss_trip))).status::text,
  'no_driver_available', 'retrying a closed search changes nothing');
update ss_trip set id = pg_temp.ss_book('ss-6', interval '0');
select is((select status::text from public.trips where id = (select id from ss_trip)),
  'searching_driver', 'the rider can book again right away');
select pg_temp.ss_end((select id from ss_trip));

-- A raised widening delay pushes the cutoff out with it.
update public.dispatch_settings set widen_after_seconds = 3600 where id;
select is(public.dispatch_give_up_at('2026-12-27 08:00:00+08'),
  '2026-12-27 09:05:00+08'::timestamptz,
  'with a 60-minute widening delay the cutoff is 65 minutes');
select pg_temp.ss_online('00000000-0000-0000-0000-0000001161b2');
update ss_trip set id = pg_temp.ss_book('ss-7', interval '16 minutes');
select is((pg_temp.ss_retry((select id from ss_trip))).status::text,
  'searching_driver', 'so at 16 minutes the narrow search simply goes on');
update public.trips set requested_at = now() - interval '62 minutes'
 where id = (select id from ss_trip);
select is((pg_temp.ss_retry((select id from ss_trip))).driver_id,
  '00000000-0000-0000-0000-0000001161b2'::uuid,
  'and the wide search still gets its turn after 60 minutes');
select pg_temp.ss_end((select id from ss_trip));
update public.dispatch_settings set widen_after_seconds = 180 where id;

select throws_ok(
  $$update public.dispatch_settings set give_up_after_seconds = 60 where id$$,
  '23514', null, 'the cutoff setting cannot go below 5 minutes');
select ok(not has_function_privilege('anon',
  'public.dispatch_give_up_at(timestamptz)', 'EXECUTE'),
  'anonymous callers cannot run the cutoff helper');

select * from finish();
rollback;
