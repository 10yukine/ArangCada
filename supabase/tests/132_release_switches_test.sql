-- pgTAP: the fix-forward switches in the release runbook work (readiness
-- plan B8). Each one is a statement an LGU admin or the owner can run while
-- people use the app, instead of restoring a backup.
begin;
select plan(8);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000132' || s)::uuid, 'sw-' || s || '@example.test',
       jsonb_build_object('display_name', 'SW ' || s, 'mobile_number', '+6391700132' || n)
  from (values ('a1', '01'), ('b1', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000132__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000132b1', (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000132c1', 'approved');
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff, idempotency_key)
select '00000000-0000-0000-0000-0000000132a1', '00000000-0000-0000-0000-0000000132b1', z.id,
       'in_progress', 'special', z.terminal_point, z.terminal_point, 'sw-t1'
  from public.toda_zones z where z.code = 'CAL-POB-01';
update public.trips set status = 'completed' where idempotency_key = 'sw-t1';
create temporary table t as select id from public.trips where idempotency_key = 'sw-t1';
grant select on t to authenticated;

-- Switch 1: close the after-trip SOS window (owner, in the SQL editor).
create or replace function public.sos_after_trip_window()
returns interval language sql immutable set search_path = '' as $$ select interval '0 minutes' $$;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000132a1', true);
select throws_ok($$select public.create_sos_report((select id from t), 'x', null, null, null, 'sw-k1')$$,
                 '22023', null, 'window at 0 minutes: no after-trip SOS');
reset role;
select lives_ok($$select public.delete_account('00000000-0000-0000-0000-0000000132b1')$$,
                'and no deletion waits for it');

-- Switch 2: each retention kind off (LGU admin).
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000132c1', true);
select lives_ok($$select public.set_retention_setting(key, period, false)
                    from public.retention_settings where enabled$$, 'every retention kind switched off');
reset role;
select is((select count(*)::integer from public.retention_settings where enabled), 0, 'none is on');
select is((select sum(public.run_retention(key))::integer from public.retention_settings), 0,
          'a run deletes nothing');

-- Switch 3: automatic pauses at 0 hours (LGU admin).
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000132c1', true);
select lives_ok($$select public.set_account_rules(0, 0, 3)$$, 'automatic pauses set to 0 hours');
reset role;
select is((select pause_hours ->> 'unpaid_fare' from public.account_rule_settings limit 1), '0',
          'unpaid fares no longer pause anyone');
select ok((select count(*) from public.admin_audit_logs where action in ('account_rules.updated',
           'retention.setting_changed') and created_at = now()) >= 2, 'each switch leaves an audit line');

select * from finish();
rollback;
