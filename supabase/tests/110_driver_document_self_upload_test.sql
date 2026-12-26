-- pgTAP: drivers send in their own documents (20261226130000).
begin;
select plan(19);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000110a1', 'dsu-driver@example.test', '{"display_name":"DSU Driver","mobile_number":"+639170011001"}'::jsonb),
  ('00000000-0000-0000-0000-0000000110a2', 'dsu-rider@example.test', '{"display_name":"DSU Rider","mobile_number":"+639170011002"}'::jsonb),
  ('00000000-0000-0000-0000-0000000110c1', 'dsu-lgu@example.test', '{"display_name":"DSU LGU","mobile_number":"+639170011003"}'::jsonb);
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0000-0000000110c1';
update public.profiles set role = 'driver' where id = '00000000-0000-0000-0000-0000000110a1';
update public.profiles set phone_verified_at = now() where id = '00000000-0000-0000-0000-0000000110a1';
insert into public.driver_profiles (id, toda_zone_id, body_number, promoted_by, verification_status)
select '00000000-0000-0000-0000-0000000110a1', id, 'DSU-1', '00000000-0000-0000-0000-0000000110c1', 'approved'
  from public.toda_zones where code = 'CAL-POB-01';

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000110a1';
select lives_ok($$insert into storage.objects (bucket_id, name) values
  ('driver-documents', '00000000-0000-0000-0000-0000000110a1/drivers_license-1798288188302.jpg')$$,
  'a driver can upload into their own folder');
select throws_ok($$insert into storage.objects (bucket_id, name) values
  ('driver-documents', '00000000-0000-0000-0000-0000000110a2/drivers_license-1798288188302.jpg')$$,
  '42501', null, 'SECURITY: not into anyone else''s');
select throws_ok($$insert into storage.objects (bucket_id, name) values
  ('driver-documents', '00000000-0000-0000-0000-0000000110a1/anything.exe')$$,
  '42501', null, 'SECURITY: and only under a document''s own name');

select throws_ok($$select public.submit_driver_document('drivers_license',
  '00000000-0000-0000-0000-0000000110a1/drivers_license-1798288188302.jpg')$$,
  '22023', null, 'a licence needs its expiry date');
select throws_ok($$select public.submit_driver_document('drivers_license',
  '00000000-0000-0000-0000-0000000110a1/drivers_license-1798288188302.jpg', public.today_in_manila() - 1)$$,
  '22023', null, 'an expired licence is turned away');
select throws_ok($$select public.submit_driver_document('or_cr',
  '00000000-0000-0000-0000-0000000110a1/or_cr-1798288188302.jpg', public.today_in_manila() + 90)$$,
  '22023', null, 'a file that never arrived cannot be recorded');
select is((select status::text from public.submit_driver_document('drivers_license',
  '00000000-0000-0000-0000-0000000110a1/drivers_license-1798288188302.jpg', public.today_in_manila() + 60)),
  'pending', 'SECURITY: what a driver sends in is never approved by itself');
select throws_ok($$select public.admin_review_driver_document(
  (select id from public.driver_documents where driver_id = '00000000-0000-0000-0000-0000000110a1'), true, null)$$,
  '42501', null, 'SECURITY: nor can the driver approve it');
update public.driver_documents set status = 'approved';
select is((select status::text from public.driver_documents
  where driver_id = '00000000-0000-0000-0000-0000000110a1'), 'pending', 'SECURITY: or write the row directly');

set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000110a2';
select throws_ok($$select public.submit_driver_document('vehicle_photo',
  '00000000-0000-0000-0000-0000000110a2/vehicle_photo-1798288188302.jpg')$$,
  '42501', null, 'SECURITY: a commuter cannot send in driver documents');

set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000110c1';
select public.admin_review_driver_document(
  (select id from public.driver_documents where driver_id = '00000000-0000-0000-0000-0000000110a1'), true, null);
select is((select license_expires_on from public.driver_profiles where id = '00000000-0000-0000-0000-0000000110a1'),
  public.today_in_manila() + 60, 'approving a licence records its expiry date');
select ok(exists(select 1 from public.admin_audit_logs where action = 'driver_document.sent_by_driver'),
  'the driver''s own upload is in the audit log');

reset role;
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select '00000000-0000-0000-0000-0000000110a1', t, '00000000-0000-0000-0000-0000000110a1/x', 'approved'
  from unnest(public.driver_required_document_types()) t where t <> 'drivers_license';
select ok(public.can_driver_go_online('00000000-0000-0000-0000-0000000110a1'), 'baseline: cleared to work');

-- Renewing early keeps the driver on the road.
insert into storage.objects (bucket_id, name) values
  ('driver-documents', '00000000-0000-0000-0000-0000000110a1/drivers_license-1798288199999.jpg');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000110a1';
select is((select earlier_valid_until from public.submit_driver_document('drivers_license',
  '00000000-0000-0000-0000-0000000110a1/drivers_license-1798288199999.jpg', public.today_in_manila() + 1000)),
  public.today_in_manila() + 30, 'the approved copy still counts for up to 30 days');
reset role;
select ok(public.can_driver_go_online('00000000-0000-0000-0000-0000000110a1'), 'so the driver can keep working');
update public.driver_documents set earlier_valid_until = public.today_in_manila() - 1 where document_type = 'drivers_license';
select ok(not public.can_driver_go_online('00000000-0000-0000-0000-0000000110a1'), 'but not once that runs out');

set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000110c1';
select public.admin_review_driver_document(
  (select id from public.driver_documents where driver_id = '00000000-0000-0000-0000-0000000110a1' and document_type = 'drivers_license'), true, null);
reset role;
select ok(public.can_driver_go_online('00000000-0000-0000-0000-0000000110a1'), 'and again once the renewal is approved');
update public.driver_documents set expires_on = public.today_in_manila() - 1 where document_type = 'or_cr';
select ok(not public.can_driver_go_online('00000000-0000-0000-0000-0000000110a1'), 'an expired registration stops bookings');

update public.profiles set status = 'suspended' where id = '00000000-0000-0000-0000-0000000110a1';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-0000000110a1';
select throws_ok($$insert into storage.objects (bucket_id, name) values
  ('driver-documents', '00000000-0000-0000-0000-0000000110a1/vehicle_photo-1798288188302.jpg')$$,
  '42501', null, 'SECURITY: a suspended driver cannot upload');

select * from finish();
rollback;
