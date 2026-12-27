-- The phone's trips list is capped at the newest 50 rows by updated_at
-- (supabase_ride_repository.dart, _subscribeToTrips). This checks that a
-- driver with many newer rows still sees an offer for a request made earlier
-- than all of them, and that by requested_at the same offer would be cut.
begin;
select plan(7);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000001171a1', 'lo-rider@example.test',
   '{"display_name":"LO Rider","mobile_number":"+639170011701"}'::jsonb),
  ('00000000-0000-0000-0000-0000001171a2', 'lo-other@example.test',
   '{"display_name":"LO Other","mobile_number":"+639170011702"}'::jsonb),
  ('00000000-0000-0000-0000-0000001171b1', 'lo-driver@example.test',
   '{"display_name":"LO Driver","mobile_number":"+639170011703"}'::jsonb);
insert into public.profiles (id, role, display_name, phone, email, status) values
  ('00000000-0000-0000-0000-0000001171a1', 'commuter', 'LO Rider', '+639170011701', 'lo-rider@example.test', 'active'),
  ('00000000-0000-0000-0000-0000001171a2', 'commuter', 'LO Other', '+639170011702', 'lo-other@example.test', 'active'),
  ('00000000-0000-0000-0000-0000001171b1', 'driver', 'LO Driver', '+639170011703', 'lo-driver@example.test', 'active')
on conflict (id) do update
  set role = excluded.role, status = excluded.status, phone = excluded.phone;
update public.profiles set phone_verified_at = now()
 where id::text like '%-0000001171__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status) values
  ('00000000-0000-0000-0000-0000001171b1',
   (select id from public.toda_zones where code = 'CAL-POB-01'),
   '00000000-0000-0000-0000-0000001171a1', 'approved')
on conflict (id) do nothing;
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select '00000000-0000-0000-0000-0000001171b1', required.dt, 'test/' || required.dt::text, 'approved'
  from unnest(public.driver_required_document_types()) required(dt);

-- The rider books while the driver is offline, and the search waits.
insert into public.driver_availability
  (driver_id, toda_zone_id, is_online, latitude, longitude) values
  ('00000000-0000-0000-0000-0000001171b1',
   (select id from public.toda_zones where code = 'CAL-POB-01'),
   false, 14.2331, 121.1650)
on conflict (driver_id) do update
  set is_online = false, latitude = excluded.latitude, longitude = excluded.longitude;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000001171a1';
select public.request_ride(14.2150, 121.1650, 14.2200, 121.1700,
                           'Pickup', 'Destination', 'lo-key-1');
reset role;
create temporary table lo_late as
  select id from public.trips where idempotency_key = 'lo-key-1';
grant select on lo_late to authenticated;
update public.trips set requested_at = now() - interval '12 minutes'
 where id = (select id from lo_late);

-- Meanwhile the driver collects 60 newer rows: 30 completed trips and 30
-- offers declined at once, all requested after the waiting search.
insert into public.trips (rider_id, driver_id, status, pickup, dropoff,
                          requested_at, completed_at, updated_at)
select '00000000-0000-0000-0000-0000001171a2', '00000000-0000-0000-0000-0000001171b1',
       case when n % 2 = 0 then 'completed' else 'no_driver_available' end::public.trip_status,
       st_setsrid(st_makepoint(121.16, 14.20), 4326),
       st_setsrid(st_makepoint(121.17, 14.21), 4326),
       now() - interval '11 minutes' + n * interval '10 seconds',
       case when n % 2 = 0 then now() - interval '11 minutes' + n * interval '10 seconds' end,
       now() - interval '11 minutes' + n * interval '10 seconds'
  from generate_series(1, 60) n;

-- The driver comes online, and the waiting search finds them.
update public.driver_availability
   set is_online = true, last_seen_at = now(), updated_at = now()
 where driver_id = '00000000-0000-0000-0000-0000001171b1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000001171a1';
select is((select driver_id from public.retry_dispatch((select id from lo_late))),
  '00000000-0000-0000-0000-0000001171b1'::uuid,
  'the search made 12 minutes ago is offered to the driver');

-- What the driver's phone asks for, through the driver's own row access.
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000001171b1';
select is((select count(*)::integer from public.trips
            where driver_id = '00000000-0000-0000-0000-0000001171b1'), 61,
  'the driver has 61 rows in all');
select is(
  (select id from public.trips
    where driver_id = '00000000-0000-0000-0000-0000001171b1'
    order by updated_at desc limit 1),
  (select id from lo_late),
  'by updated_at the offer is the newest row');
select ok(
  (select id from lo_late) in (
    select id from public.trips
     where driver_id = '00000000-0000-0000-0000-0000001171b1'
     order by updated_at desc limit 50),
  'so the newest 50 by updated_at include the offer');
select ok(
  (select id from lo_late) not in (
    select id from public.trips
     where driver_id = '00000000-0000-0000-0000-0000001171b1'
     order by requested_at desc limit 50),
  'while the newest 50 by requested_at would leave it out');
reset role;

-- Accepting keeps it newest; the hourly place purge doesn't move old rows.
update public.trips set requested_at = now() - interval '40 days'
 where driver_id = '00000000-0000-0000-0000-0000001171b1'
   and id <> (select id from lo_late) and status = 'completed';
create temporary table lo_before as
  select id, updated_at from public.trips
   where driver_id = '00000000-0000-0000-0000-0000001171b1';
select public.purge_trip_places(interval '29 days');
select is(
  (select count(*)::integer from public.trips t join lo_before b using (id)
    where t.updated_at is distinct from b.updated_at), 0,
  'purging old places leaves every updated_at as it was');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000001171b1';
select public.accept_ride((select id from lo_late));
select is(
  (select id from public.trips
    where driver_id = '00000000-0000-0000-0000-0000001171b1'
    order by updated_at desc limit 1),
  (select id from lo_late),
  'after accepting, the live trip is still the newest row');
reset role;

select * from finish();
rollback;
