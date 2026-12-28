-- pgTAP: replaced driver files never approved are queued for deletion;
-- approved files are always kept (20261228120000).
begin;
select plan(15);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000122' || s)::uuid, 'rc-' || s || '@example.test',
       jsonb_build_object('display_name', 'RC ' || s, 'mobile_number', '+6391700122' || n)
  from (values ('b1', '01'), ('c1', '02')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case right(id::text, 2)
  when 'c1' then 'admin' else 'driver' end::public.user_role
 where id::text like '%-0000000122__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000122b1',
        (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000122c1', 'approved');
insert into public.driver_documents (driver_id, document_type, storage_path, status)
values ('00000000-0000-0000-0000-0000000122b1', 'mtop_franchise', 'b1/mtop-1.jpg', 'pending'),
       ('00000000-0000-0000-0000-0000000122b1', 'toda_membership', 'b1/toda-1.jpg', 'approved');

create function pg_temp.send(p_type text, p_path text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000122b1', true);
  update public.driver_documents set storage_path = p_path, status = 'pending'
   where driver_id = '00000000-0000-0000-0000-0000000122b1'
     and document_type = p_type::public.document_type;
$$;
create function pg_temp.queued(p_path text) returns boolean language sql as $$
  select exists (select 1 from public.driver_document_file_cleanup
                  where storage_path = p_path and deleted_at is null);
$$;

select pg_temp.send('mtop_franchise', 'b1/mtop-2.jpg');
select ok(pg_temp.queued('b1/mtop-1.jpg'), 'a pending file replaced before review is queued');
select is((select replaced_by::text from public.driver_document_file_cleanup
            where storage_path = 'b1/mtop-1.jpg'),
          '00000000-0000-0000-0000-0000000122b1', 'with who replaced it');

select pg_temp.send('toda_membership', 'b1/toda-2.jpg');
select ok(not pg_temp.queued('b1/toda-1.jpg'), 'an approved file replaced by a renewal is kept');

update public.driver_documents set status = 'rejected', rejection_reason = 'Blurred'
 where storage_path = 'b1/toda-2.jpg';
select pg_temp.send('toda_membership', 'b1/toda-3.jpg');
select ok(pg_temp.queued('b1/toda-2.jpg'), 'a rejected renewal is queued once replaced');

update public.driver_documents set status = 'approved' where storage_path = 'b1/toda-3.jpg';
update public.driver_documents set status = 'rejected', rejection_reason = 'Re-check'
 where storage_path = 'b1/toda-3.jpg';
select pg_temp.send('toda_membership', 'b1/toda-4.jpg');
select ok(not pg_temp.queued('b1/toda-3.jpg'), 'a file approved once is kept even if rejected later');

select pg_temp.send('mtop_franchise', 'b1/mtop-1.jpg');
select ok(not pg_temp.queued('b1/mtop-1.jpg'), 'a queued file put back in use leaves the queue');

create temporary table claimed as select * from public.claim_document_file_cleanup(50);
select is((select array_agg(storage_path order by storage_path) from claimed),
          array['b1/mtop-2.jpg', 'b1/toda-2.jpg'], 'only replaced, unapproved, unused files are handed out');
select is((select count(*)::integer from public.claim_document_file_cleanup(50)), 0,
          'nothing is handed out twice straight away');

select public.finish_document_file_cleanup(
  (select id from claimed where storage_path = 'b1/toda-2.jpg'), 'Storage: 503');
select is((select last_error from public.driver_document_file_cleanup where storage_path = 'b1/toda-2.jpg'),
          'Storage: 503', 'a failed delete is kept for admins');
select ok(pg_temp.queued('b1/toda-2.jpg'), 'and stays queued for a retry');

select public.finish_document_file_cleanup((select id from claimed where storage_path = 'b1/mtop-2.jpg'));
select public.finish_document_file_cleanup((select id from claimed where storage_path = 'b1/mtop-2.jpg'));
select ok(not pg_temp.queued('b1/mtop-2.jpg'), 'a deleted file is marked done');
select is((select count(*)::integer from public.admin_audit_logs
            where action = 'driver_document.replaced_file_deleted'
              and target_profile_id = '00000000-0000-0000-0000-0000000122b1'),
          1, 'one audit entry per deletion, even if reported twice');

grant select on claimed to authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000122b1', true);
select throws_ok('select * from public.claim_document_file_cleanup(5)', '42501', null,
                 'SECURITY: a driver cannot hand out deletions');
select is((select count(*)::integer from public.driver_document_file_cleanup), 0,
          'SECURITY: a driver cannot read the queue');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000122c1', true);
select is((select count(*)::integer from public.driver_document_file_cleanup
            where driver_id = '00000000-0000-0000-0000-0000000122b1'), 2,
          'an admin can see the queue and its failures');
reset role;

select * from finish();
rollback;
