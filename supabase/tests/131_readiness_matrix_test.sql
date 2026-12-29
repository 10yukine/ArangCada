-- pgTAP: readiness-plan rows that a database test can cover.
-- M5: signed-in trip participants can read trips.ended_at (the app reads it
--     through the trips stream, which the generated contract can't see).
-- V2: a TODA admin of another zone can't see an SOS report.
-- V4: only LGU admins read the audit log, not TODA admins or riders.
-- V7: a report stays, as "Deleted account", after its reporter deletes theirs.
begin;
select plan(9);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000131' || s)::uuid, 'rm-' || s || '@example.test',
       jsonb_build_object('display_name', 'RM ' || s, 'mobile_number', '+6391700131' || n)
  from (values ('a1', '01'), ('a2', '02'), ('b1', '03'), ('c1', '04'), ('d1', '05'), ('d2', '06')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000131__';
-- c1 is an LGU admin; d1 is the TODA admin of the trip's zone, d2 of another.
insert into public.admin_scopes (admin_id, scope, toda_zone_id)
select '00000000-0000-0000-0000-0000000131d1'::uuid, 'toda', id from public.toda_zones where code = 'CAL-POB-01'
union all
select '00000000-0000-0000-0000-0000000131d2'::uuid, 'toda', id from public.toda_zones where code = 'CAL-CAN-01';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000131b1', (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000131c1', 'approved');
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff, idempotency_key)
select '00000000-0000-0000-0000-0000000131a1', '00000000-0000-0000-0000-0000000131b1', z.id,
       'in_progress', 'special', z.terminal_point, z.terminal_point, 'rm-t1'
  from public.toda_zones z where z.code = 'CAL-POB-01';
create temporary table t as select id from public.trips where idempotency_key = 'rm-t1';
grant select on t to authenticated;
create function pg_temp.act(text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000131' || $1, true)::text, null::void $$;
grant execute on function pg_temp.act(text) to authenticated;
insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
values ('00000000-0000-0000-0000-0000000131a1', 'block.added', '00000000-0000-0000-0000-0000000131b1', '{}');

set local role authenticated;
select pg_temp.act('a1');
select lives_ok($$select public.create_sos_report((select id from t), 'Unsafe', null, null, null, 'rm-k1')$$,
                'the rider sends an SOS during the trip');
reset role;
update public.trips set status = 'completed' where id = (select id from t);

set local role authenticated;
select pg_temp.act('a1');
select ok((select ended_at is not null from public.trips where id = (select id from t)),
          'M5: the rider reads ended_at');
select pg_temp.act('b1');
select ok((select ended_at is not null from public.trips where id = (select id from t)),
          'M5: the driver reads ended_at');
select pg_temp.act('d1');
select is((select count(*)::integer from public.sos_reports where idempotency_key = 'rm-k1'), 1,
          'V2: the TODA admin of the zone sees the report');
select pg_temp.act('d2');
select is((select count(*)::integer from public.sos_reports where idempotency_key = 'rm-k1'), 0,
          'V2: a TODA admin of another zone does not');
select is((select count(*)::integer from public.admin_audit_logs), 0, 'V4: a TODA admin reads no audit line');
select pg_temp.act('a2');
select is((select count(*)::integer from public.admin_audit_logs), 0, 'V4: nor does a rider');
select pg_temp.act('c1');
select ok((select count(*) from public.admin_audit_logs) > 0, 'V4: the LGU admin does');
reset role;

set local session_replication_role = replica;
update public.trips set ended_at = clock_timestamp() - interval '11 minutes' where id = (select id from t);
set local session_replication_role = origin;
select public.delete_account('00000000-0000-0000-0000-0000000131a1');
select is((select coalesce(reporter_id::text, 'none') || ' ' || reporter_display_name
             from public.sos_reports where idempotency_key = 'rm-k1'),
          'none Deleted account', 'V7: the report stays, as a deleted account');

select * from finish();
rollback;
