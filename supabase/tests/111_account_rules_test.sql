-- pgTAP: account rules (20261226140000).
begin;
select plan(32);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000111' || s)::uuid, 'ar-' || s || '@example.test',
       jsonb_build_object('display_name', 'AR ' || s, 'mobile_number', '+6391700111' || n)
  from (values ('a1', '01'), ('b1', '02'), ('b2', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case right(id::text, 2)
  when 'a1' then 'commuter' when 'c1' then 'admin' else 'driver' end::public.user_role
 where id::text like '%-0000000111__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select id, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000000111c1', 'approved'
  from public.profiles where id::text like '%-0000000111b_';
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select d.id, t, d.id || '/x', 'approved'
  from public.driver_profiles d, unnest(public.driver_required_document_types()) t
 where d.id::text like '%-0000000111b_';

create function pg_temp.act_as(p text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000111' || p, true);
$$;
create function pg_temp.online() returns void language sql as $$
  insert into public.driver_availability (driver_id, toda_zone_id, is_online, latitude, longitude, last_seen_at)
  select d.id, d.toda_zone_id, true, st_y(z.terminal_point), st_x(z.terminal_point), now()
    from public.driver_profiles d join public.toda_zones z on z.id = d.toda_zone_id
   where d.id::text like '%-0000000111b_'
  on conflict (driver_id) do update set is_online = true, last_seen_at = now();
$$;
create function pg_temp.book(p_key text) returns uuid language sql as $$
  select driver_id from public.request_ride(
    (select st_y(terminal_point) from public.toda_zones where code = 'CAL-POB-01'),
    (select st_x(terminal_point) from public.toda_zones where code = 'CAL-POB-01'),
    (select st_y(terminal_point) + 0.003 from public.toda_zones where code = 'CAL-POB-01'),
    (select st_x(terminal_point) from public.toda_zones where code = 'CAL-POB-01'),
    'Pickup', 'Drop-off', p_key, 1, (select app_fare_enabled from public.mobile_settings limit 1));
$$;
create function pg_temp.finish(p_key text, p_driver text) returns uuid language sql as $$
  update public.trips set status = 'completed', completed_at = now(),
         driver_id = ('00000000-0000-0000-0000-0000000111' || p_driver)::uuid
   where idempotency_key = p_key returning id;
$$;

-- Personal blocks -----------------------------------------------------------
select pg_temp.online();
select pg_temp.act_as('a1');
select ok(pg_temp.book('ar-1') is not null, 'baseline: a driver is found');
create temporary table trip as select pg_temp.finish('ar-1', 'b1') as id;
grant select on trip to authenticated;
set local role authenticated;
select lives_ok($$select public.block_trip_counterpart((select id from trip))$$, 'a commuter blocks the driver of a shared trip');
select is((select count(*)::int from public.personal_blocks), 1, 'and sees it in their own list');
select pg_temp.act_as('b1');
select is((select count(*)::int from public.personal_blocks), 0, 'SECURITY: the driver is not told');
select pg_temp.act_as('b2');
select throws_ok($$select public.block_trip_counterpart((select id from trip))$$, '42501', null, 'SECURITY: only from a trip you shared');
reset role;
select pg_temp.online();
select pg_temp.act_as('a1');
select is(pg_temp.book('ar-2'), '00000000-0000-0000-0000-0000000111b2'::uuid, 'the blocked driver is passed over');
select pg_temp.finish('ar-2', 'b2');
update public.driver_availability set is_online = false where driver_id::text like '%b2';
update public.driver_availability set is_online = true, last_seen_at = now() where driver_id::text like '%b1';
select ok(pg_temp.book('ar-3') is null, 'alone online, a blocked driver still gets nothing');
update public.trips set status = 'cancelled_by_rider' where idempotency_key = 'ar-3';
delete from public.personal_blocks;
insert into public.personal_blocks values ('00000000-0000-0000-0000-0000000111b1', '00000000-0000-0000-0000-0000000111a1', 'AR a1');
select ok(pg_temp.book('ar-4') is null, 'and it works when the driver is the one who blocked');
update public.trips set status = 'cancelled_by_rider' where idempotency_key = 'ar-4';
set local role authenticated;
select pg_temp.act_as('b1');
delete from public.personal_blocks;
reset role;
select pg_temp.act_as('a1');
select is(pg_temp.book('ar-5'), '00000000-0000-0000-0000-0000000111b1'::uuid, 'unblocking matches them again');
select pg_temp.finish('ar-5', 'b1');

-- Strikes -------------------------------------------------------------------
select pg_temp.act_as('b1');
select public.create_complaint((select id from trip), 'disputed_fare', 'Argued about the fare', 'ar-c0');
select is((select count(*)::int from public.commuter_strikes), 0, 'a disagreement over the fare pauses nothing');
select public.create_complaint((select id from trip), 'unpaid_fare', 'Left without paying', 'ar-c1');
select is((select paused_until from public.commuter_strikes), now() + interval '6 hours', 'an unpaid fare pauses booking for six hours');
select public.create_complaint((select id from public.trips where idempotency_key = 'ar-5'), 'unpaid_fare', 'Again', 'ar-c2');
select is((select count(*)::int from public.commuter_strikes), 1, 'the same driver cannot stack a second one');
update public.trips set completed_at = now() - interval '3 days' where idempotency_key = 'ar-2';
select pg_temp.act_as('b2');
select public.create_complaint((select id from public.trips where idempotency_key = 'ar-2'), 'unpaid_fare', 'Late report', 'ar-c3');
select is((select count(*)::int from public.commuter_strikes), 1, 'nor can a report filed days later pause anything');
select pg_temp.act_as('a1');
select throws_like($$select pg_temp.book('ar-6')$$, 'Booking is paused on your account until%', 'SECURITY: the server refuses the booking');
select throws_like($$select pg_temp.book('ar-6')$$, '%or ask your TODA office.', 'the message also works on build 4063, which has no Reports and blocks screen');

set local role authenticated;
select is((select category from public.reports_about_me() where paused_until is not null), 'unpaid_fare', 'the commuter sees what kind of report it was');
select is((select count(*)::int from public.complaints), 0, 'SECURITY: but not the report itself');
select is((select count(*)::int from public.commuter_strikes), 0, 'SECURITY: or the strike record');
select lives_ok($$select public.answer_report((select id from public.reports_about_me() where paused_until is not null), 'I paid in cash')$$, 'they can dispute it');
select throws_ok($$select public.answer_report((select id from public.reports_about_me() where my_statement is not null), 'Again')$$, '22023', null, 'once');
select pg_temp.act_as('b1');
select throws_ok($$select public.answer_report((select id from public.complaints where idempotency_key = 'ar-c1'), 'x')$$, '42501', null, 'SECURITY: only the person reported can answer');
select is((select count(*)::int from public.complaint_answers), 0, 'SECURITY: the reporter cannot read the answer');
select pg_temp.act_as('c1');
select is((select statement from public.complaint_answers), 'I paid in cash', 'the administrator can');
select public.update_complaint_status((select id from public.complaints where idempotency_key = 'ar-c1'), 'dismissed', 'Receipt shown');
reset role;
select pg_temp.act_as('a1');
select ok(public.booking_paused_until('00000000-0000-0000-0000-0000000111a1') is null, 'dismissing the report lifts the pause');

-- Suspensions ---------------------------------------------------------------
set local role authenticated;
select throws_ok($$select public.admin_suspend_profile('00000000-0000-0000-0000-0000000111b1', now() + interval '1 day', 'x')$$, '42501', null, 'SECURITY: only an administrator suspends');
select pg_temp.act_as('c1');
select throws_ok($$select public.admin_suspend_profile('00000000-0000-0000-0000-0000000111b1', now() - interval '1 day', 'x')$$, '22023', null, 'an end date must be in the future');
select public.admin_suspend_profile('00000000-0000-0000-0000-0000000111b1', now() + interval '1 day', 'Reckless driving');
reset role;
select ok(not public.can_driver_go_online('00000000-0000-0000-0000-0000000111b1'), 'the driver is suspended');
select set_config('request.jwt.claim.sub', '', true);
select public.apply_account_schedule();
select is((select status::text from public.profiles where id::text like '%0111b1'), 'suspended', 'and stays so before the end date');
update public.profiles set suspended_until = now() - interval '1 minute' where id::text like '%0111b1';
select is(public.apply_account_schedule(), 1, 'when it passes, nobody has to sign in');
select ok(public.can_driver_go_online('00000000-0000-0000-0000-0000000111b1'), 'the driver is working again');
select ok((select suspended_until is null from public.profiles where id::text like '%0111b1'), 'with no end date left behind');
select ok(exists (select 1 from public.admin_audit_logs where action = 'profile.unsuspend' and actor_id is null), 'and it is in the audit log');

select * from finish();
rollback;
