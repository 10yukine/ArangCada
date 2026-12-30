-- pgTAP: race fixes S1 to S5 (20261229190000, 20261229200000), as far as one
-- connection can show them. S1 is shown here in full. S2 to S5 only happen
-- when two calls overlap, so scripts/race_checks/races.py and races2.py show
-- those; here they are checked by what each function now does.
begin;
select plan(16);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000135' || s)::uuid, 'rf-' || s || '@example.test',
       jsonb_build_object('display_name', 'RF ' || s, 'mobile_number', '+6391700135' || n)
  from (values ('a1', '01'), ('b1', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000135__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000135b1', (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000135c1', 'approved');
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff, idempotency_key)
select '00000000-0000-0000-0000-0000000135a1', '00000000-0000-0000-0000-0000000135b1', z.id,
       'completed', 'special', z.terminal_point, z.terminal_point, 'rf-t1'
  from public.toda_zones z where z.code = 'CAL-POB-01';
insert into public.sos_reports (trip_id, toda_zone_id, reporter_role, reporter_display_name, toda_name,
                                reason, status, admin_note, idempotency_key, updated_at)
select t.id, t.toda_zone_id, 'commuter', 'RF a1', 'TODA', 'Unsafe', 'escalated', 'Called the TODA',
       'rf-k1', '2026-12-30 00:10:00.123456+00'
  from public.trips t where t.idempotency_key = 'rf-t1';
insert into public.complaints (trip_id, toda_zone_id, complainant_role, complainant_display_name,
                               respondent_display_name, toda_name, category, description,
                               idempotency_key, status, admin_note, updated_at)
select t.id, t.toda_zone_id, 'commuter', 'RF a1', 'RF b1', 'TODA', 'overcharged', 'Too much',
       'rf-c1', 'investigating', 'Asked the driver', '2026-12-30 00:10:00.123456+00'
  from public.trips t where t.idempotency_key = 'rf-t1';
create temporary table r as
  select (select id from public.sos_reports where idempotency_key = 'rf-k1') sos,
         (select id from public.complaints where idempotency_key = 'rf-c1') complaint;
grant select on r to authenticated;

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000135c1', true);
-- S1, SOS: a stale screen is refused and changes nothing.
select throws_ok($$select public.update_sos_status((select sos from r), 'acknowledged', '',
                   '2026-12-30 00:09:00+00')$$, '22023',
                 'Another administrator changed this report. Check it again before you change it.',
                 'S1: an SOS change from an old screen is refused');
select is((select status || ' / ' || admin_note from public.sos_reports where idempotency_key = 'rf-k1'),
          'escalated / Called the TODA', 'S1: status and note are unchanged');
select throws_ok($$select public.update_sos_status((select sos from r), 'acknowledged', '',
                   '2026-12-30 00:10:00.123455+00')$$, '22023', null,
                 'S1: one microsecond off is still stale');
select lives_ok($$select public.update_sos_status((select sos from r), 'investigating', 'Checked',
                  '2026-12-30 00:10:00.123456+00')$$, 'S1: the current version is accepted');
select lives_ok($$select public.update_sos_status((select sos from r), 'escalated', 'Back to the TODA')$$,
                'S1: no version given keeps the old behaviour');
-- S1, complaint.
select throws_ok($$select public.update_complaint_status((select complaint from r), 'acknowledged', '',
                   '2026-12-30 00:09:00+00')$$, '22023', null,
                 'S1: a complaint change from an old screen is refused');
select is((select status || ' / ' || admin_note from public.complaints where idempotency_key = 'rf-c1'),
          'investigating / Asked the driver', 'S1: the complaint is unchanged');
select lives_ok($$select public.update_complaint_status((select complaint from r), 'resolved', 'Refunded',
                  '2026-12-30 00:10:00.123456+00')$$, 'S1: the current complaint version is accepted');
select lives_ok($$select public.update_complaint_status((select complaint from r), 'resolved', 'Refunded')$$,
                'S1: no version given keeps working for complaints');
reset role;
select is((select count(*)::integer from pg_proc where proname in ('update_sos_status', 'update_complaint_status')),
          2, 'S1: one version of each, no overload');
select ok(has_function_privilege('authenticated', 'public.update_sos_status(uuid,text,text,timestamptz)', 'execute')
          and not has_function_privilege('anon', 'public.update_sos_status(uuid,text,text,timestamptz)', 'execute'),
          'S1: same grants');
select ok(position('update_sos_status(p_report_id, ''acknowledged''' in
                   pg_get_functiondef('public.acknowledge_new_sos(uuid)'::regprocedure)) > 0,
          'S1: acknowledge_new_sos still calls it with three arguments');

-- S2 to S5: what each function does now.
select ok(position('reporter_id = auth.uid() and trip_id = p_trip_id' in
                   pg_get_functiondef('public.create_sos_report(uuid,text,double precision,double precision,double precision,text)'::regprocedure)) > 0,
          'S2: a resend that loses the race gets its own saved report');
select ok(pg_get_functiondef('public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer,boolean)'::regprocedure)
          like '%for no key update%', 'S3: booking locks the profile for no key update');
select ok(position('driver_availability where driver_id = p_user_id for update' in
                   pg_get_functiondef('public.delete_account(uuid)'::regprocedure)) > 0,
          'S4: deletion locks driver availability first');
select ok(pg_get_functiondef('public.submit_trip_rating(uuid,integer,text)'::regprocedure)
          like '%when unique_violation then%already rated%', 'S5: a double rating says already rated');

select * from finish();
rollback;
