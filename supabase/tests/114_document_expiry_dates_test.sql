-- pgTAP: expiry dates and notices (20261226180000).
begin;
select plan(18);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000114' || s)::uuid, 'ex-' || s || '@example.test',
       jsonb_build_object('display_name', 'EX ' || s, 'mobile_number', '+6391700114' || n)
  from (values ('a1', '01'), ('b1', '02'), ('b2', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case right(id::text, 2)
  when 'a1' then 'commuter' when 'c1' then 'admin' else 'driver' end::public.user_role
 where id::text like '%-0000000114__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select id, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000000114c1', 'approved'
  from public.profiles where id::text like '%-0000000114b_';
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select d.id, t, d.id || '/x', 'approved'
  from public.driver_profiles d, unnest(public.driver_required_document_types()) t
 where d.id::text like '%-0000000114b_';

create function pg_temp.act_as(p text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000114' || p, true);
$$;
update public.driver_documents set status = 'pending' where driver_id::text like '%114b1' and document_type = 'drivers_license';
create temporary table doc as
  select id, storage_path from public.driver_documents where driver_id::text like '%114b1' and document_type = 'drivers_license';
create function pg_temp.days(n integer) returns date language sql as $$ select public.today_in_manila() + n $$;
grant select on doc to authenticated;

set local role authenticated;
select pg_temp.act_as('b1');
select throws_ok($$select public.admin_set_document_expiry(id, storage_path, pg_temp.days(90)) from doc$$, '42501', null, 'SECURITY: a driver cannot set the date');
select pg_temp.act_as('c1');
select throws_ok($$select public.admin_review_driver_file(id, storage_path, true) from doc$$, '22023',
  'Enter the expiry date before you approve this document.', 'a licence needs its date first');
select throws_ok($$select public.admin_set_document_expiry(id, 'another/file.jpg', pg_temp.days(90)) from doc$$, '22023', null, 'the date is for the file on screen');
select throws_ok($$select public.admin_set_document_expiry(id, storage_path, pg_temp.days(9000)) from doc$$, '22023', null, 'a typing mistake is refused');
select lives_ok($$select public.admin_set_document_expiry(id, storage_path, pg_temp.days(90)) from doc$$, 'the date is saved');
select is((select license_expires_on from public.driver_profiles where id::text like '%114b1'), null, 'but not on the record before approval');
select lives_ok($$select public.admin_review_driver_file(id, storage_path, true) from doc$$, 'now it can be approved');
select is((select license_expires_on from public.driver_profiles where id::text like '%114b1'), pg_temp.days(90), 'and the record has the date');
select lives_ok($$select public.admin_set_document_expiry(id, storage_path, pg_temp.days(20)) from doc$$, 'a wrong date can be corrected');
select is((select license_expires_on from public.driver_profiles where id::text like '%114b1'), pg_temp.days(20), 'on the record too');
select throws_ok('select public.send_document_expiry_notices()', '42501', null, 'SECURITY: nobody can set off notices');
reset role;

create function pg_temp.notices() returns text language sql as $$
  select string_agg(document_type || ' ' || days_ahead, ', ' order by document_type::text, days_ahead desc)
    from public.document_expiry_notices where driver_id::text like '%114__';
$$;
delete from public.document_expiry_notices;
select public.send_document_expiry_notices();
select is(pg_temp.notices(), 'drivers_license 30', 'told once a month ahead');
select public.send_document_expiry_notices();
select is(pg_temp.notices(), 'drivers_license 30', 'and not again the next day');
update public.driver_documents set expires_on = pg_temp.days(0) where id = (select id from doc);
select public.send_document_expiry_notices();
select ok(pg_temp.notices() like '%drivers_license 1%', 'a nearer date is a new notice');
update public.driver_documents set expires_on = null where id = (select id from doc);
update public.driver_profiles set license_expires_on = pg_temp.days(-3) where id::text like '%114b1';
select public.send_document_expiry_notices();
select ok(pg_temp.notices() like '%drivers_license -1%', 'an old licence without a date goes by the record');
update public.driver_documents set expires_on = pg_temp.days(5) where driver_id::text like '%114b2' and document_type = 'or_cr';
update public.profiles set status = 'suspended' where id::text like '%114b2';
select public.send_document_expiry_notices();
select ok(pg_temp.notices() not like '%or_cr%', 'a suspended or archived driver is left alone');
update public.profiles set status = 'active' where id::text like '%114b2';
select public.send_document_expiry_notices();
select ok(pg_temp.notices() like '%or_cr 7%', 'until they are back');
update public.driver_documents set status = 'rejected', rejection_reason = 'Blurred', earlier_valid_until = pg_temp.days(1)
 where driver_id::text like '%114b2' and document_type = 'or_cr';
select public.send_document_expiry_notices();
select ok(pg_temp.notices() like '%or_cr 1%', 'a turned-down renewal still warns before the earlier paper stops counting');
select * from finish();
rollback;
