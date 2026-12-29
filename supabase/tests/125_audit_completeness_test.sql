-- pgTAP: audit completeness (plan table "Audit coverage"). Every admin
-- function that changes data writes admin_audit_logs itself or calls one that
-- does; a successful action writes one entry, a refused one writes none, and
-- personal details are refused in the entry.
begin;
select plan(9);

select is((
  with recursive f as (
    select p.proname, p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.provolatile = 'v'
       and p.prosrc ~* '(insert into|update public|delete from)'),
  audited(proname) as (
    select proname from f where prosrc ~* 'admin_audit_logs'
    union
    select f.proname from f join audited a on f.prosrc ~* ('public\.' || a.proname || '\('))
  select coalesce(string_agg(proname, ', ' order by proname), '')
    from f
   where prosrc ~* 'is_admin\(|admin_scope'
     and proname not in (select proname from audited)),
  '', 'every admin function that changes data leaves an audit entry, directly or through another');

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000125' || s)::uuid, 'au-' || s || '@example.test',
       jsonb_build_object('display_name', 'AU ' || s, 'mobile_number', '+6391700125' || n)
  from (values ('a1', '01'), ('c1', '02')) v(s, n);
update public.profiles set phone_verified_at = now(),
       role = case right(id::text, 2) when 'c1' then 'admin' else 'commuter' end::public.user_role
 where id::text like '%-0000000125__';
insert into public.trips (rider_id, toda_zone_id, status, ride_type, pickup, dropoff)
select '00000000-0000-0000-0000-0000000125a1', z.id, 'completed', 'special', z.terminal_point, z.terminal_point
  from public.toda_zones z where z.code = 'CAL-POB-01';
insert into public.sos_reports (trip_id, toda_zone_id, reporter_id, reporter_role, reporter_display_name,
                                toda_name, reason, idempotency_key)
select t.id, t.toda_zone_id, t.rider_id, 'commuter', 'AU a1', 'Test', 'Synthetic', 'au-1'
  from public.trips t where t.rider_id = '00000000-0000-0000-0000-0000000125a1';

create function pg_temp.entries(p_action text) returns integer language sql as $$
  select count(*)::integer from public.admin_audit_logs where action = p_action $$;
create temporary table r as select id from public.sos_reports where idempotency_key = 'au-1';
grant select on r to authenticated;

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000125a1', true);
select throws_ok('select public.update_sos_status((select id from r), ''acknowledged'', null)', '42501', null,
                 'a commuter cannot change a report');
select throws_ok('select public.set_account_rules(6, 6, 3)', '42501', null,
                 'or the account rules');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000125c1', true);
select lives_ok('select public.update_sos_status((select id from r), ''acknowledged'', null)',
                'an admin acknowledges a report');
select lives_ok('select public.set_account_rules(8, 6, 3)', 'and changes the account rules');
reset role;
select is(pg_temp.entries('safety.acknowledged'), 1, 'one entry for the acknowledgement');
select is(pg_temp.entries('account_rules.updated'), 1, 'one entry for the rules change, none for the refused tries');
select is((select actor_id::text from public.admin_audit_logs where action = 'safety.acknowledged'),
          '00000000-0000-0000-0000-0000000125c1', 'with who did it');
select throws_ok($$insert into public.admin_audit_logs (actor_id, action, metadata)
                   values ('00000000-0000-0000-0000-0000000125c1', 'test', '{"phone": "0917"}')$$,
                 '23514', null, 'an entry never holds a phone number');

select * from finish();
rollback;
