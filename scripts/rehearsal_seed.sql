-- Synthetic rows for scripts/rehearse_migrations.sh (main's schema).
insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000999' || s)::uuid, 'rh-' || s || '@example.test',
       jsonb_build_object('display_name', 'RH ' || s, 'mobile_number', '+6391700999' || n)
  from (values ('a1', '01'), ('a2', '02'), ('b1', '03'), ('b2', '04'), ('c1', '05')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000999__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select id, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000000999c1', 'approved'
  from public.profiles where id::text like '%-0000000999b_';
insert into public.driver_documents (driver_id, document_type, storage_path, status)
select d.id, t, d.id || '/' || t || '-1.jpg', 'approved'
  from public.driver_profiles d, unnest(array['drivers_license', 'or_cr', 'mtop_franchise',
       'toda_membership']::public.document_type[]) t
 where d.id::text like '%-0000000999b_';
insert into public.driver_availability (driver_id, toda_zone_id, is_online, latitude, longitude)
select id, (select id from public.toda_zones where code = 'CAL-POB-01'), false, 14.2, 121.16
  from public.profiles where id::text like '%-0000000999b_';
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff, requested_at)
select ('00000000-0000-0000-0000-0000000999' || r)::uuid, ('00000000-0000-0000-0000-0000000999' || d)::uuid,
       z.id, 'completed', 'special', z.terminal_point, z.terminal_point, now() - (n || ' days')::interval
  from public.toda_zones z, (values ('a1', 'b1', 1), ('a2', 'b2', 5), ('a1', 'b2', 40)) v(r, d, n)
 where z.code = 'CAL-POB-01';
insert into public.sos_reports (trip_id, toda_zone_id, reporter_role, reporter_display_name, toda_name,
                                reason, idempotency_key, status)
select t.id, t.toda_zone_id, 'commuter', 'RH a1', 'Test', 'Synthetic', 'rh-sos-1', 'resolved'
  from public.trips t where t.rider_id::text like '%999a1' limit 1;
