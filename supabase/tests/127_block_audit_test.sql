-- pgTAP: a block leaves one audit line of who blocked whom (20261229120000).
begin;
select plan(8);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000127' || s)::uuid, 'bk-' || s || '@example.test',
       jsonb_build_object('display_name', 'BK ' || s, 'mobile_number', '+6391700127' || n)
  from (values ('a1', '01'), ('a2', '02'), ('b1', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000127__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000127b1', (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000127c1', 'approved');
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff)
select '00000000-0000-0000-0000-0000000127a1', '00000000-0000-0000-0000-0000000127b1', z.id,
       'completed', 'special', z.terminal_point, z.terminal_point
  from public.toda_zones z where z.code = 'CAL-POB-01';
create temporary table trip as
  select id from public.trips where rider_id = '00000000-0000-0000-0000-0000000127a1';
grant select on trip to authenticated;
create function pg_temp.lines() returns integer language sql as $$
  select count(*)::integer from public.admin_audit_logs
   where action = 'block.added' and actor_id::text like '%-0000000127__' $$;

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000127a2', true);
select throws_ok('select public.block_trip_counterpart((select id from trip))', '42501', null,
                 'someone not on the trip cannot block');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000127a1', true);
select lives_ok('select public.block_trip_counterpart((select id from trip))', 'the rider blocks the driver');
select lives_ok('select public.block_trip_counterpart((select id from trip))', 'and again');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000127b1', true);
select lives_ok('select public.block_trip_counterpart((select id from trip))', 'the driver blocks the rider');
reset role;
select is(pg_temp.lines(), 2, 'one line per real block, none for a refused or repeated one');
select is((select actor_id::text || ' ' || target_profile_id::text from public.admin_audit_logs
            where action = 'block.added' and actor_id = '00000000-0000-0000-0000-0000000127a1'),
          '00000000-0000-0000-0000-0000000127a1 00000000-0000-0000-0000-0000000127b1',
          'who blocked whom');
select is((select metadata::text || coalesce(reason, '') from public.admin_audit_logs
            where action = 'block.added' and actor_id = '00000000-0000-0000-0000-0000000127a1'),
          '{}', 'and nothing else');
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000127a1', true);
select is((select count(*)::integer from public.admin_audit_logs), 0,
          'SECURITY: the person who blocked cannot read the line');
reset role;

select * from finish();
rollback;
