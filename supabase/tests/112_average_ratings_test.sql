-- pgTAP: average ratings (20261226150000).
begin;
select plan(19);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000112' || s)::uuid, 'av-' || s || '@example.test',
       jsonb_build_object('display_name', 'AV ' || s, 'mobile_number', '+6391700112' || n)
  from (values ('a1', '01'), ('b1', '02'), ('b2', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case right(id::text, 2)
  when 'a1' then 'commuter' when 'c1' then 'admin' else 'driver' end::public.user_role
 where id::text like '%-0000000112__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select id, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000000112c1', 'approved'
  from public.profiles where id::text like '%-0000000112b_';
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select d.id, t, d.id || '/x', 'approved'
  from public.driver_profiles d, unnest(public.driver_required_document_types()) t
 where d.id::text like '%-0000000112b_';

create function pg_temp.act_as(p text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000112' || p, true);
$$;
create function pg_temp.trip(p_status text) returns uuid language sql as $$
  insert into public.trips (id, rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff)
  select gen_random_uuid(), '00000000-0000-0000-0000-0000000112a1', '00000000-0000-0000-0000-0000000112b1', id, p_status::public.trip_status,
         'special', terminal_point, terminal_point
    from public.toda_zones where code = 'CAL-POB-01' returning id;
$$;
create function pg_temp.rate(p_stars integer) returns void language sql as $$
  insert into public.trip_ratings (trip_id, toda_zone_id, toda_name, rater_id, rater_role, rater_display_name, ratee_id, ratee_display_name, stars, created_at)
  select pg_temp.trip('completed'), id, name, '00000000-0000-0000-0000-0000000112a1', 'commuter', 'AV a1', '00000000-0000-0000-0000-0000000112b1', 'AV b1', p_stars, now() - interval '2 days'
    from public.toda_zones where code = 'CAL-POB-01';
$$;
create temporary table live as select pg_temp.trip('accepted') as id;
grant select on live to authenticated;

select pg_temp.rate(5), pg_temp.rate(4);
set local role authenticated;
select pg_temp.act_as('b1');
select results_eq('select average, total from public.average_rating()', 'values (null::numeric, 2)',
  'two ratings are too few to show an average');
reset role;
select pg_temp.rate(4);
set local role authenticated;
select results_eq('select average, total from public.average_rating()', 'values (4.3, 3)', 'three are enough');
select pg_temp.act_as('a1');
select results_eq('select average, total from public.average_rating((select id from live))', 'values (4.3, 3)',
  'the commuter sees the driver''s while the trip is live');
select results_eq('select average, total from public.average_rating()', 'values (null::numeric, 0)',
  'and their own, which is empty');
select pg_temp.act_as('b2');
select is_empty('select * from public.average_rating((select id from live))', 'SECURITY: nobody else sees it through the trip');
select is_empty('select * from public.driver_average_ratings()', 'SECURITY: a driver cannot list the averages');
select pg_temp.act_as('a1');
select is_empty('select * from public.driver_average_ratings()', 'SECURITY: nor can the commuter who gave the ratings');
reset role;
update public.trips set status = 'completed' where id = (select id from live);
set local role authenticated;
select is_empty('select * from public.average_rating((select id from live))', 'it ends with the trip');
select pg_temp.act_as('c1');
select is((select average from public.driver_average_ratings() where driver_id::text like '%112b1'), 4.3, 'an administrator sees it');
reset role;
insert into public.trip_ratings (trip_id, toda_zone_id, toda_name, rater_id, rater_role, rater_display_name, ratee_id, ratee_display_name, stars, created_at)
select pg_temp.trip('completed'), id, name, '00000000-0000-0000-0000-0000000112a1', r, 'AV a1', '00000000-0000-0000-0000-0000000112b1', 'AV b1', 1, t
  from public.toda_zones, (values ('driver', now() - interval '2 days'), ('commuter', now())) v(r, t) where code = 'CAL-POB-01';
set local role authenticated;
select pg_temp.act_as('b1');
select results_eq('select average, total from public.average_rating()', 'values (4.3, 3)',
  'neither today''s rating nor one earned as a commuter moves it');

-- The review's fixes (20261226160000) ----------------------------------------
select pg_temp.act_as('c1');
select throws_ok($$select public.admin_review_driver_file(
    (select id from public.driver_documents where driver_id::text like '%112b1' limit 1), 'an/older/file.jpg', true)$$,
  '22023', null, 'an answer about an older file is refused');
select lives_ok($$select public.admin_review_driver_file(id, storage_path, false, 'Blurred')
    from public.driver_documents where driver_id::text like '%112b1' limit 1$$, 'and one about the current file is taken');
select throws_ok('select public.set_account_rules(null, 6, 3)', '22023', null, 'a missing number is refused');
reset role;
insert into public.sos_reports (id, trip_id, reporter_id, status, toda_zone_id, toda_name, reporter_role, reporter_display_name, reason, idempotency_key)
select '00000000-0000-0000-0000-0000000112f1', (select id from live), '00000000-0000-0000-0000-0000000112a1', 'new', id, name,
       'commuter', 'AV a1', 'other', 'av-sos'
  from public.toda_zones where code = 'CAL-POB-01';
set local role authenticated;
select is(public.acknowledge_new_sos('00000000-0000-0000-0000-0000000112f1'), true, 'the first pop-up acknowledges');
select lives_ok($$select public.update_sos_status('00000000-0000-0000-0000-0000000112f1', 'escalated', 'Police sent')$$, 'someone escalates');
select is(public.acknowledge_new_sos('00000000-0000-0000-0000-0000000112f1'), false, 'a second pop-up changes nothing');
select public.admin_suspend_profile('00000000-0000-0000-0000-0000000112b2', now() + interval '3 days', 'Test');
select ok((select suspended and suspended_until > now() from public.account_flags() where profile_id::text like '%112b2'),
  'the LGU sees when a suspension ends');
select pg_temp.act_as('a1');
select is_empty('select * from public.account_flags()', 'SECURITY: a commuter sees no flags');
select throws_ok($$select public.acknowledge_new_sos('00000000-0000-0000-0000-0000000112f1')$$, '42501', null,
  'SECURITY: nor can they acknowledge');
select * from finish();
rollback;
