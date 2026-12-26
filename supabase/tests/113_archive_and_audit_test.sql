-- pgTAP: archive, restore and the audit log (20261226170000).
begin;
select plan(30);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000113' || s)::uuid, 'ad-' || s || '@example.test',
       jsonb_build_object('display_name', 'AD ' || s, 'mobile_number', '+6391700113' || n)
  from (values ('a1', '01'), ('b1', '02'), ('b2', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case right(id::text, 2)
  when 'a1' then 'commuter' when 'c1' then 'admin' else 'driver' end::public.user_role
 where id::text like '%-0000000113__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select id, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000000113c1', 'approved'
  from public.profiles where id::text like '%-0000000113b_';
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select d.id, t, d.id || '/x', 'approved'
  from public.driver_profiles d, unnest(public.driver_required_document_types()) t
 where d.id::text like '%-0000000113b_';

create function pg_temp.act_as(p text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000113' || p, true);
$$;
create function pg_temp.trip(p_status text) returns uuid language sql as $$
  insert into public.trips (id, rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff)
  select gen_random_uuid(), '00000000-0000-0000-0000-0000000113a1', '00000000-0000-0000-0000-0000000113b1', id, p_status::public.trip_status,
         'special', terminal_point, terminal_point
    from public.toda_zones where code = 'CAL-POB-01' returning id;
$$;
create function pg_temp.rate(p_stars integer) returns void language sql as $$
  insert into public.trip_ratings (trip_id, toda_zone_id, toda_name, rater_id, rater_role, rater_display_name, ratee_id, ratee_display_name, stars, created_at)
  select pg_temp.trip('completed'), id, name, '00000000-0000-0000-0000-0000000113a1', 'commuter', 'AD a1', '00000000-0000-0000-0000-0000000113b1', 'AD b1', p_stars, now() - interval '2 days'
    from public.toda_zones where code = 'CAL-POB-01';
$$;
create temporary table live as select pg_temp.trip('accepted') as id;
grant select on live to authenticated;

select pg_temp.rate(2);
insert into public.complaints (id, trip_id, toda_zone_id, toda_name, complainant_id, complainant_display_name, complainant_role,
  respondent_id, respondent_display_name, category, description, status, idempotency_key)
select '00000000-0000-0000-0000-0000000113d1', (select id from live), id, name, '00000000-0000-0000-0000-0000000113a1', 'AD a1', 'commuter',
       '00000000-0000-0000-0000-0000000113b1', 'AD b1', 'overcharged', 'Too much', 'new', 'ad-c1'
  from public.toda_zones where code = 'CAL-POB-01';

set local role authenticated;
-- Archive ------------------------------------------------------------------
select pg_temp.act_as('b2');
select throws_ok($$select public.archive_record('driver', '00000000-0000-0000-0000-0000000113b1', 'Left')$$, '42501', null, 'SECURITY: a driver cannot archive');
select throws_ok('select * from public.audit_log()', '42501', null, 'SECURITY: nor read the audit log');
select is_empty('select * from public.archived_records()', 'SECURITY: nor see the archive');
select throws_ok('select * from public.record_archive', '42501', null, 'SECURITY: the table itself is closed');
select pg_temp.act_as('c1');
select throws_ok($$select public.archive_record('complaint', '00000000-0000-0000-0000-0000000113d1', 'Old')$$, '55000', null, 'an open report cannot be archived');
select throws_ok($$select public.archive_record('driver', '00000000-0000-0000-0000-0000000113b1', 'Left the TODA')$$, '55000', null, 'nor a driver on a trip');
select throws_ok($$select public.archive_record('driver', '00000000-0000-0000-0000-0000000113b2', ' ')$$, '22023', null, 'nor anything without a reason');
select lives_ok($$select public.update_complaint_status('00000000-0000-0000-0000-0000000113d1', 'resolved', 'Paid back')$$, 'resolve the report');
select lives_ok($$select public.archive_record('complaint', '00000000-0000-0000-0000-0000000113d1', 'Closed')$$, 'then it can be archived');
select lives_ok($$select public.archive_record('driver', '00000000-0000-0000-0000-0000000113b2', 'Left the TODA')$$, 'a driver too');
select lives_ok($$select public.archive_record('driver', '00000000-0000-0000-0000-0000000113b2', 'Twice')$$, 'a second time changes nothing');
select results_eq($$select kind, title, reason from public.archived_records() order by kind$$,
  $$values ('complaint', 'AD a1 about AD b1', 'Closed'), ('driver', 'AD b2', 'Left the TODA')$$, 'both are listed by name');
select is((select keep_until from public.archived_records() where kind = 'driver'),
  ((now() at time zone 'Asia/Manila')::date + interval '3 years')::date, 'and kept for three years');
select is((select status::text from public.profiles where id::text like '%113b2'), 'suspended', 'an archived driver cannot work');
select throws_ok($$select public.admin_suspend_profile('00000000-0000-0000-0000-0000000113b2', now() + interval '7 days', 'From an old screen')$$,
  '55000', 'This driver is archived. Restore them first.', 'nobody can suspend them from a console that still lists them');
select throws_ok($$select public.admin_set_profile_status('00000000-0000-0000-0000-0000000113b2', 'active', 'Back')$$, '55000', null, 'or reactivate them');
select is(jsonb_array_length(public.archived_records_json()), 2, 'the console gets the whole archive as one value');
select lives_ok($$select public.restore_record('driver', '00000000-0000-0000-0000-0000000113b2')$$, 'restore');
select is((select status::text from public.profiles where id::text like '%113b2'), 'active', 'and the driver is active again');
select public.admin_suspend_profile('00000000-0000-0000-0000-0000000113b2', now() + interval '3 days', 'Three days');
select public.archive_record('driver', '00000000-0000-0000-0000-0000000113b2', 'Left the TODA');
select is((select suspended_until from public.profiles where id::text like '%113b2'), null, 'a timed suspension does not end inside the archive');
select public.restore_record('driver', '00000000-0000-0000-0000-0000000113b2');
select ok((select suspended_until > now() from public.profiles where id::text like '%113b2'), 'and picks up again after it');
select public.archive_record('driver', '00000000-0000-0000-0000-0000000113b2', 'Left the TODA');

-- Signing in and out ---------------------------------------------------------
reset role;
insert into auth.sessions (id, user_id, user_agent) values
  ('00000000-0000-0000-0000-0000000113e1', '00000000-0000-0000-0000-0000000113a1', 'Dart/3.12 (dart:io)');
delete from auth.sessions where id = '00000000-0000-0000-0000-0000000113e1';
insert into auth.sessions (user_id, user_agent) values ('00000000-0000-0000-0000-0000000113b2', 'Mozilla/5.0');
set local role authenticated;
select pg_temp.act_as('c1');
select bag_eq($$select action, actor_name, detail from public.audit_log('sign_ins', 'ad a1')$$,
  $$values ('account.signed_in', 'AD a1', 'app'), ('account.signed_out', 'AD a1', 'app')$$, 'signing in and out is logged, and can be searched by name');
select results_eq($$select actor_name, target_name, detail from public.audit_log('reports', 'AD a1') where action = 'complaint.filed'$$,
  $$values ('AD a1', 'AD b1', 'overcharged')$$, 'so is a report');
select is((select count(*)::int from public.audit_log('accounts', 'AD b2') where action in ('record.archived', 'record.restored')), 5, 'and every archive and restore');

-- Pages do not skip rows written at the same moment ----------------------------
create temporary table page1 as select * from public.audit_log(null, 'AD ', null, null, 4);
select is((select count(*)::int from public.audit_log(null, 'AD ', null, null, 200)),
  4 + (select count(*)::int from public.audit_log(null, 'AD ',
        (select at from page1 order by at, id limit 1), (select id from page1 order by at, id limit 1), 200)),
  'the next page starts right after the last');

-- Deleting an account ----------------------------------------------------------
reset role;
select lives_ok($$select public.delete_account('00000000-0000-0000-0000-0000000113b2')$$, 'an archived, signed-in driver can still delete the account');
select is((select count(*)::int from public.record_archive where kind = 'driver'), 0, 'and the mark goes with it');
set local role authenticated;
select is_empty($$select * from public.audit_log(null, 'AD b2')$$, 'and no name stays in the log');
select ok(exists (select 1 from public.audit_log('sign_ins') where actor_name = 'Deleted account'), 'though what happened does');
reset role;
select ok(not has_table_privilege('authenticated', 'public.record_archive', 'select'), 'SECURITY: still closed');
select * from finish();
rollback;
