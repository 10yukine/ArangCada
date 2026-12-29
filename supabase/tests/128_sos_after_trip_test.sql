-- pgTAP: one SOS per person for 10 minutes after a trip ends (20261229130000).
begin;
select plan(24);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000128' || s)::uuid, 'sa-' || s || '@example.test',
       jsonb_build_object('display_name', 'SA ' || s, 'mobile_number', '+6391700128' || n)
  from (values ('a1', '01'), ('a2', '02'), ('b1', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000128__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000128b1', (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000128c1', 'approved');

-- Trips are made one at a time (one live trip per rider and driver).
create temporary table t (k text, id uuid);
grant select on t to authenticated;
create function pg_temp.start(text, boolean) returns uuid language sql as $$
  insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff)
  select '00000000-0000-0000-0000-0000000128a1',
         case when $2 then '00000000-0000-0000-0000-0000000128b1'::uuid end,
         z.id, case when $2 then 'in_progress' else 'searching_driver' end::public.trip_status,
         'special', z.terminal_point, z.terminal_point
    from public.toda_zones z where z.code = 'CAL-POB-01'
  returning id $$;
create function pg_temp.trip(text) returns uuid language sql as $$ select id from t where k = $1 $$;
grant execute on function pg_temp.trip(text) to authenticated;
create function pg_temp.reports(text) returns integer language sql as $$
  select count(*)::integer from public.sos_reports where trip_id = pg_temp.trip($1) $$;
insert into t values ('t1', pg_temp.start('t1', true));

-- The end time.
select is((select ended_at from public.trips where id = pg_temp.trip('t1')), null, 'a live trip has no end time');
update public.trips set status = 'completed', completed_at = now() where id = pg_temp.trip('t1');
select is((select ended_at from public.trips where id = pg_temp.trip('t1')), now(), 'ending a trip records when');
update public.trips set pickup_label = 'moved', updated_at = now() + interval '1 hour' where id = pg_temp.trip('t1');
select is((select ended_at from public.trips where id = pg_temp.trip('t1')), now(), 'a later edit does not move it');
update public.trips set ended_at = now() + interval '1 day' where id = pg_temp.trip('t1');
select is((select ended_at from public.trips where id = pg_temp.trip('t1')), now(), 'nor does writing it directly');
select is(public.sos_after_trip_window(), interval '10 minutes', 'the window is 10 minutes');

-- A report during the trip (t2), then the trip ends.
insert into t values ('t2', pg_temp.start('t2', true));
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000128a1', true);
select is((select after_trip from public.create_sos_report(pg_temp.trip('t2'), 'During', null, null, null, 'sa-k1')),
          false, 'a report during the trip is not marked');
reset role;
update public.trips set status = 'completed' where id = pg_temp.trip('t2');
insert into t values ('t3', pg_temp.start('t3', true));
update public.trips set status = 'cancelled_by_rider' where id = pg_temp.trip('t3');
insert into t values ('t4', pg_temp.start('t4', true));
update public.trips set status = 'cancelled_by_driver' where id = pg_temp.trip('t4');
insert into t values ('t6', pg_temp.start('t6', false));
update public.trips set status = 'no_driver_available' where id = pg_temp.trip('t6');
-- t5: completed with no end time, like a trip that ended before this migration.
insert into t values ('t5', pg_temp.start('t5', true));
set local session_replication_role = replica;
update public.trips set status = 'completed' where id = pg_temp.trip('t5');
update public.trips set ended_at = clock_timestamp() - interval '9 minutes 50 seconds'
 where id in (pg_temp.trip('t2'), pg_temp.trip('t3'), pg_temp.trip('t4'));
update public.trips set ended_at = clock_timestamp() - interval '10 minutes 10 seconds'
 where id = pg_temp.trip('t1');
set local session_replication_role = origin;

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000128a1', true);
select is((select after_trip from public.create_sos_report(pg_temp.trip('t2'), 'After', 14.2, 121.1, 10, 'sa-k2')),
          true, 'just under 10 minutes after: accepted and marked, though one was sent during the trip');
select throws_ok($$select public.create_sos_report(pg_temp.trip('t2'), 'Again', null, null, null, 'sa-k3')$$,
                 '22023', null, 'a second new report after the trip is refused');
select is((select reason from public.create_sos_report(pg_temp.trip('t2'), 'After', null, null, null, 'sa-k2')),
          'After', 'a retry with the same key returns the saved report');
select throws_ok($$select public.create_sos_report(pg_temp.trip('t2'), '  ', null, null, null, 'sa-k4')$$,
                 '22023', null, 'a reason is still required');
select lives_ok($$select public.create_sos_report(pg_temp.trip('t3'), 'Cancelled', null, null, null, 'sa-k5')$$,
                'cancelled by the rider, with a driver: accepted');
select lives_ok($$select public.create_sos_report(pg_temp.trip('t4'), 'Cancelled', null, null, null, 'sa-k6')$$,
                'cancelled by the driver: accepted');
select throws_ok($$select public.create_sos_report(pg_temp.trip('t1'), 'Late', null, null, null, 'sa-k7')$$,
                 '22023', null, 'just over 10 minutes after: refused');
select throws_ok($$select public.create_sos_report(pg_temp.trip('t5'), 'Old', null, null, null, 'sa-k8')$$,
                 '22023', null, 'a trip with no recorded end stays closed');
select throws_ok($$select public.create_sos_report(pg_temp.trip('t6'), 'None', null, null, null, 'sa-k9')$$,
                 '22023', null, 'a search that found no driver stays closed');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000128b1', true);
select is((select reporter_role from public.create_sos_report(pg_temp.trip('t2'), 'Driver after', null, null, null, 'sa-k10')),
          'driver', 'the driver gets their own report after the trip');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000128a2', true);
select throws_ok($$select public.create_sos_report(pg_temp.trip('t2'), 'Outsider', null, null, null, 'sa-k11')$$,
                 '42501', null, 'someone not on the trip is refused');
select throws_ok($$select public.create_sos_report(pg_temp.trip('t2'), 'After', null, null, null, 'sa-k2')$$,
                 '42501', null, 'and cannot use another person''s key');
reset role;

select is(pg_temp.reports('t2'), 3, 't2: one during, one rider after, one driver after');
select is((select count(*)::integer from public.sos_reports where trip_id = pg_temp.trip('t2') and after_trip), 2,
          'two marked as after the trip');
select is((select count(*)::integer from public.trip_events
            where trip_id = pg_temp.trip('t2') and event_type = 'safety.sos_reported'
              and metadata = '{"after_trip": true}'::jsonb), 2,
          'the trip events say which reports came after the trip');
select is(pg_temp.reports('t1') + pg_temp.reports('t5') + pg_temp.reports('t6'), 0, 'nothing saved for refused trips');

-- An admin can acknowledge an after-trip report as usual.
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000128c1', true);
select lives_ok($$select public.acknowledge_new_sos((select id from public.sos_reports where idempotency_key = 'sa-k5'))$$,
                'an admin acknowledges an after-trip report');
reset role;
select is((select status from public.sos_reports where idempotency_key = 'sa-k5'), 'acknowledged', 'and it is acknowledged');

select * from finish();
rollback;
