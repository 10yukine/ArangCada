-- pgTAP: close_stale_searches() (20261228100000) closes searches nobody is
-- retrying once dispatch_give_up_at() has passed, and nothing younger.
begin;
select plan(7);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000001210' || s)::uuid, 'sw-' || s || '@example.test',
       jsonb_build_object('display_name', 'SW ' || s, 'mobile_number', '+6391700121' || n)
  from (values ('a1', '01'), ('a2', '02'), ('a3', '03'), ('b1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(),
       role = case when right(id::text, 2) = 'b1' then 'driver' else 'commuter' end::public.user_role
 where id::text like '%-0000001210__';

create function pg_temp.trip(p_rider text, p_status text, p_age interval, p_driver uuid default null)
returns uuid language sql as $$
  insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff,
                            requested_at, accept_by)
  select ('00000000-0000-0000-0000-0000001210' || p_rider)::uuid, p_driver, z.id,
         p_status::public.trip_status, 'special', z.terminal_point, z.terminal_point,
         now() - p_age, case when p_status = 'driver_assigned' then now() - interval '1 minute' end
    from public.toda_zones z where z.code = 'CAL-POB-01'
  returning id;
$$;

create temporary table t as select
  pg_temp.trip('a1', 'searching_driver', interval '20 minutes') old_search,
  pg_temp.trip('a2', 'searching_driver', interval '2 minutes') young_search,
  pg_temp.trip('a3', 'driver_assigned', interval '20 minutes',
               '00000000-0000-0000-0000-0000001210b1') old_offer;

select is(public.close_stale_searches(), 2, 'two stale trips are closed');
select is((select status::text from public.trips where id = (select old_search from t)),
          'no_driver_available', 'a 20-minute search is closed');
select is((select status::text from public.trips where id = (select young_search from t)),
          'searching_driver', 'a 2-minute search is left alone');
select is((select status::text from public.trips where id = (select old_offer from t)),
          'no_driver_available', 'an unanswered old offer is closed');
select is((select count(*)::integer from public.trip_events
            where trip_id in ((select old_search from t), (select old_offer from t))
              and event_type = 'ride.no_driver_available'
              and metadata->>'by' = 'sweep'),
          2, 'each closure is recorded');
select is(public.close_stale_searches(), 0, 'running again closes nothing');
select ok(not has_function_privilege('authenticated', 'public.close_stale_searches()', 'execute'),
          'riders and drivers cannot call the sweep');

select * from finish();
rollback;
