-- 20261227090000: driver_earnings_summary gives the same totals the earnings
-- screen used to add up on the phone, for the signed-in driver only.
begin;
select plan(13);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000011501', 'es-driver@example.test',
   '{"display_name":"ES Driver","mobile_number":"+639170011501"}'::jsonb),
  ('00000000-0000-0000-0000-000000011502', 'es-other@example.test',
   '{"display_name":"ES Other","mobile_number":"+639170011502"}'::jsonb),
  ('00000000-0000-0000-0000-000000011503', 'es-rider@example.test',
   '{"display_name":"ES Rider","mobile_number":"+639170011503"}'::jsonb);

create temporary table es_day (day_start timestamptz, day_end timestamptz);
-- A Manila day: Dec 27 2026, 00:00 to 24:00 at +08.
insert into es_day values
  ('2026-12-27 00:00:00+08', '2026-12-28 00:00:00+08');
grant select on es_day to authenticated;

create function pg_temp.es_trip(
  driver uuid, status text, fare numeric, fee numeric, done timestamptz
) returns void language plpgsql as $$
declare v_id uuid;
begin
  insert into public.trips (rider_id, driver_id, status, pickup, dropoff,
                            final_fare, completed_at)
  values ('00000000-0000-0000-0000-000000011503', driver,
          status::public.trip_status,
          st_setsrid(st_makepoint(121.16, 14.20), 4326),
          st_setsrid(st_makepoint(121.17, 14.21), 4326),
          fare, done)
  returning id into v_id;
  -- The booking trigger sets system_fee from the fare policy, so set the
  -- fee this test needs afterwards.
  update public.trips set system_fee = fee where id = v_id;
end;
$$;

-- The driver: two trips today, one with a fee, one with no final fare.
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'completed',
  60.00, 5.00, '2026-12-27 10:00:00+08');
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'completed',
  null, 0, '2026-12-27 12:00:00+08');
-- Edges of the day: 23:59 the night before, 00:01 and 23:59 today, 00:00 next.
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'completed',
  40.15, 1.10, '2026-12-26 23:59:00+08');
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'completed',
  30.00, 0, '2026-12-27 00:01:00+08');
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'completed',
  25.50, 0.50, '2026-12-27 23:59:00+08');
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'completed',
  20.00, 0, '2026-12-28 00:00:00+08');
-- Trips that never count: cancelled, in progress, and another driver's.
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'cancelled_by_rider',
  99.00, 0, null);
select pg_temp.es_trip('00000000-0000-0000-0000-000000011501', 'in_progress',
  99.00, 0, null);
select pg_temp.es_trip('00000000-0000-0000-0000-000000011502', 'completed',
  77.00, 0, '2026-12-27 09:00:00+08');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000011501';

-- Today: 5500 + 0 + 3000 + 2500 = 11000 centavos over 4 trips.
select is((select today_centavos from public.driver_earnings_summary(
  (select day_start from es_day), (select day_end from es_day))), 11000::bigint,
  'today adds fare less fee in centavos for trips inside the day');
select is((select today_trips from public.driver_earnings_summary(
  (select day_start from es_day), (select day_end from es_day))), 4,
  'today counts the trip with no final fare too');
-- All time: 11000 + 3905 + 2000 = 16905 over 6 trips.
select is((select total_centavos from public.driver_earnings_summary(
  (select day_start from es_day), (select day_end from es_day))), 16905::bigint,
  'all time covers every completed trip, none of the cancelled or open ones');
select is((select total_trips from public.driver_earnings_summary(
  (select day_start from es_day), (select day_end from es_day))), 6,
  'all time counts only completed trips of this driver');
select is((select today_trips from public.driver_earnings_summary(
  '2026-12-26 00:00:00+08', '2026-12-27 00:00:00+08')), 1,
  '23:59 the night before belongs to the day before');
select is((select today_trips from public.driver_earnings_summary(
  '2026-12-28 00:00:00+08', '2026-12-29 00:00:00+08')), 1,
  'midnight belongs to the next day');

set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000011502';
select is((select total_centavos from public.driver_earnings_summary(
  (select day_start from es_day), (select day_end from es_day))), 7700::bigint,
  'another driver sees only their own trip');

set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000011503';
select is((select (today_centavos, today_trips, total_centavos, total_trips)::text
  from public.driver_earnings_summary(
  (select day_start from es_day), (select day_end from es_day))), '(0,0,0,0)',
  'the rider of those trips gets zeros');

set local request.jwt.claim.sub = '';
select is((select total_trips from public.driver_earnings_summary(
  (select day_start from es_day), (select day_end from es_day))), 0,
  'no identity gets zeros');
reset role;

select ok(not has_function_privilege('anon',
  'public.driver_earnings_summary(timestamptz, timestamptz)', 'EXECUTE'),
  'anonymous callers cannot run it');
select ok(has_function_privilege('authenticated',
  'public.driver_earnings_summary(timestamptz, timestamptz)', 'EXECUTE'),
  'signed-in callers can run it');
select is((select prosecdef from pg_proc
  where oid = 'public.driver_earnings_summary(timestamptz, timestamptz)'::regprocedure),
  false, 'it runs as the caller, so row security still applies');

-- 500 seeded trips: the function matches adding each trip the screen's way.
select pg_temp.es_trip('00000000-0000-0000-0000-000000011502', 'completed',
  round((10 + random() * 140)::numeric, 2), round((random() * 3)::numeric, 2),
  '2026-12-20 08:00:00+08'::timestamptz + n * interval '23 minutes')
  from generate_series(1, 500) n;
create temporary table es_expected as
select sum(round((final_fare - system_fee) * 100))::bigint as centavos,
       count(*)::integer as trips
  from public.trips
 where driver_id = '00000000-0000-0000-0000-000000011502'
   and status = 'completed';
grant select on es_expected to authenticated;
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000011502';
select is(
  (select (total_centavos, total_trips)::text from public.driver_earnings_summary(
    (select day_start from es_day), (select day_end from es_day))),
  (select (centavos, trips)::text from es_expected),
  'for 501 trips it matches adding each trip one by one');
reset role;

select * from finish();
rollback;
