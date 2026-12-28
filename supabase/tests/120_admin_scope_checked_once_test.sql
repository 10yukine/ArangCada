-- pgTAP: admin scope checked once per query (20261228090000).
begin;
select plan(10);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000120' || s)::uuid, 'as-' || s || '@example.test',
       jsonb_build_object('display_name', 'AS ' || s, 'mobile_number', '+6391700120' || n)
  from (values ('a1', '01'), ('b1', '02'), ('c1', '03'), ('c2', '04')) v(s, n);
update public.profiles set phone_verified_at = now(),
       role = case right(id::text, 2) when 'a1' then 'commuter' else 'admin' end::public.user_role
 where id::text like '%-0000000120__';
insert into public.admin_scopes (admin_id, scope, toda_zone_id)
select ('00000000-0000-0000-0000-0000000120' || s)::uuid, 'toda', z.id
  from (values ('c1'), ('c2')) v(s), public.toda_zones z where z.code = 'CAL-POB-01';
-- c2 is no longer an active administrator.
update public.profiles set status = 'suspended' where id = '00000000-0000-0000-0000-0000000120c2';

insert into public.trips (rider_id, toda_zone_id, status, ride_type, pickup, dropoff)
select '00000000-0000-0000-0000-0000000120a1', z.id, 'completed', 'special', z.terminal_point, z.terminal_point
  from public.toda_zones z where z.code in ('CAL-POB-01', 'CAL-CAN-01');
insert into public.trip_ratings (trip_id, toda_zone_id, toda_name, rater_id, rater_role, rater_display_name, ratee_display_name, stars)
select t.id, t.toda_zone_id, 'Z', t.rider_id, 'commuter', 'AS a1', 'D', 5
  from public.trips t where t.rider_id = '00000000-0000-0000-0000-0000000120a1';

create function pg_temp.act_as(p text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000120' || p, true);
$$;
create function pg_temp.mine(p_table text) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute format('select count(*) from public.%I where %s', p_table,
    case p_table when 'trips' then 'rider_id' else 'rater_id' end
    || ' = ''00000000-0000-0000-0000-0000000120a1''') into n;
  return n;
end $$;
grant execute on function pg_temp.mine(text) to authenticated;

set local role authenticated;
select pg_temp.act_as('b1');
select is(pg_temp.mine('trips'), 2::bigint, 'an LGU administrator sees trips in every zone');
select is(pg_temp.mine('trip_ratings'), 2::bigint, 'and every rating');
select pg_temp.act_as('c1');
select is(pg_temp.mine('trips'), 1::bigint, 'a TODA administrator sees their own zone''s trip');
select is(pg_temp.mine('trip_ratings'), 1::bigint, 'and only that zone''s rating');
select is((select count(*) from public.trips t join public.toda_zones z on z.id = t.toda_zone_id
            where t.rider_id = '00000000-0000-0000-0000-0000000120a1' and z.code = 'CAL-CAN-01'),
          0::bigint, 'and no trip in another zone');
select pg_temp.act_as('c2');
select is(pg_temp.mine('trips'), 0::bigint, 'a suspended TODA administrator sees no trips');
select is((select count(*) from public.admin_toda_zone_ids()), 0::bigint,
          'and has no zones');
select pg_temp.act_as('a1');
select is(pg_temp.mine('trip_ratings'), 2::bigint, 'the rider still sees the ratings they gave');
select is((select count(*) from public.admin_toda_zone_ids()), 0::bigint,
          'a rider has no admin zones');
reset role;

select is((select count(*) from pg_policies
            where schemaname = 'public' and tablename <> 'toda_zones'
              and qual like '%has_admin_scope%'),
          0::bigint, 'no row policy calls has_admin_scope per row any more');

select * from finish();
rollback;
