-- pgTAP: an account can't be deleted while the after-trip SOS window of a
-- trip it shared is open (readiness plan B4, 20261229140000).
begin;
select plan(9);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000129' || s)::uuid, 'dw-' || s || '@example.test',
       jsonb_build_object('display_name', 'DW ' || s, 'mobile_number', '+6391700129' || n)
  from (values ('a1', '01'), ('a2', '02'), ('b1', '03'), ('b2', '04'), ('c1', '05')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000129__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select ('00000000-0000-0000-0000-0000000129' || s)::uuid, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000000129c1', 'approved'
  from (values ('b1'), ('b2')) v(s);
-- t1: a1 with b1, ends now. t2: a2 with b2, ended before the update (no ended_at).
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff, idempotency_key)
select ('00000000-0000-0000-0000-0000000129' || r)::uuid, ('00000000-0000-0000-0000-0000000129' || d)::uuid,
       z.id, 'in_progress', 'special', z.terminal_point, z.terminal_point, 'dw-' || k
  from public.toda_zones z, (values ('t1', 'a1', 'b1'), ('t2', 'a2', 'b2')) v(k, r, d)
 where z.code = 'CAL-POB-01';
update public.trips set status = 'completed' where idempotency_key = 'dw-t1';
set local session_replication_role = replica;
update public.trips set status = 'completed' where idempotency_key = 'dw-t2';
set local session_replication_role = origin;

select throws_ok($$select public.delete_account('00000000-0000-0000-0000-0000000129b1')$$,
                 '55000', null, 'the driver must wait for the window to close');
select throws_ok($$select public.delete_account('00000000-0000-0000-0000-0000000129a1')$$,
                 '55000', null, 'so must the rider');
select ok((select driver_id is not null and rider_id is not null from public.trips where idempotency_key = 'dw-t1'),
          'both people are still on the trip');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000129a1', true);
select is((select after_trip from public.create_sos_report(
             (select id from public.trips where idempotency_key = 'dw-t1'), 'Unsafe', null, null, null, 'dw-k1')),
          true, 'the rider can still send the after-trip SOS');
reset role;

select lives_ok($$select public.delete_account('00000000-0000-0000-0000-0000000129b2')$$,
                'a trip that ended before the update holds nothing up');

update public.trips set ended_at = clock_timestamp() - interval '10 minutes 1 second'
 where idempotency_key = 'dw-t1';
-- ended_at never moves through an update, so move it the way a clock would.
select is((select ended_at < clock_timestamp() - interval '10 minutes' from public.trips where idempotency_key = 'dw-t1'),
          false, 'ended_at stays fixed against a plain update');
set local session_replication_role = replica;
update public.trips set ended_at = clock_timestamp() - interval '10 minutes 1 second'
 where idempotency_key = 'dw-t1';
set local session_replication_role = origin;
select lives_ok($$select public.delete_account('00000000-0000-0000-0000-0000000129b1')$$,
                'after the window the driver can delete');
select is((select reporter_display_name from public.sos_reports where idempotency_key = 'dw-k1'), 'DW a1',
          'the rider''s report stays');
select is((select count(*)::integer from public.admin_audit_logs where action = 'account.deleted'
            and created_at = now()), 2, 'two deletions, two lines');

select * from finish();
rollback;
