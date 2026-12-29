-- pgTAP: record keeping as settings (20261229090000). Synthetic rows only.
begin;
select plan(43);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000124' || s)::uuid, 'rt-' || s || '@example.test',
       jsonb_build_object('display_name', 'RT ' || s, 'mobile_number', '+6391700124' || n)
  from (values ('a1', '01'), ('b1', '02'), ('b2', '03'), ('b3', '04'), ('c1', '05')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000124__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
select id, (select id from public.toda_zones where code = 'CAL-POB-01'),
       '00000000-0000-0000-0000-0000000124c1', 'approved'
  from public.profiles where id::text like '%-0000000124b_';

create function pg_temp.id(p text) returns uuid language sql as $$
  select ('00000000-0000-0000-0000-0000000124' || p)::uuid $$;
create function pg_temp.act(p text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', pg_temp.id(p)::text, true)::text, null::void $$;
create function pg_temp.trip(p_age interval) returns uuid language sql as $$
  insert into public.trips (rider_id, toda_zone_id, status, ride_type, pickup, dropoff, requested_at)
  select pg_temp.id('a1'), z.id, 'completed', 'special', z.terminal_point, z.terminal_point, now() - p_age
    from public.toda_zones z where z.code = 'CAL-POB-01'
  returning id $$;

-- Defaults
select is((select string_agg(key || '=' || period::text || ':' || enabled, ' ' order by key)
             from public.retention_settings),
          'approved_documents=3 years:false location_data=48:00:00:false reports=3 years:false trip_places=29 days:true',
          'periods as chosen; only trip places is switched on, as it already runs');

-- Changing a setting
set local role authenticated;
select pg_temp.act('b1');
select throws_ok($$select public.set_retention_setting('reports', '1 year', true)$$, '42501', null,
                 'SECURITY: a driver cannot change record keeping');
select throws_ok('select * from public.retention_preview()', '42501', null,
                 'SECURITY: a driver cannot preview deletions');
select is((select count(*)::integer from public.retention_settings), 0, 'SECURITY: or read the settings');
select throws_ok('select public.run_retention(''reports'')', '42501', null,
                 'SECURITY: nobody signed in can run a purge');
select pg_temp.act('c1');
select throws_ok($$select public.set_retention_setting('trip_places', '30 days', true)$$, '22023', null,
                 'trip places can never be kept past 29 days');
select throws_ok($$select public.set_retention_setting('reports', '6 months', true)$$, '22023', null,
                 'reports cannot drop below a year by mistake');
select lives_ok($$select public.set_retention_setting('location_data', '48 hours', true)$$, 'an admin switches one on');
select lives_ok($$select public.set_retention_setting('location_data', '48 hours', true)$$, 'saving it unchanged');
reset role;
select is((select count(*)::integer from public.admin_audit_logs
            where action = 'retention.setting_changed' and actor_id = pg_temp.id('c1')),
          1, 'one audit entry per real change');
select is((select metadata->>'new_enabled' || ' ' || (metadata->>'key') from public.admin_audit_logs
            where action = 'retention.setting_changed' and actor_id = pg_temp.id('c1')),
          'true location_data', 'with what changed');

-- Location data: 48 hours, offline drivers only
insert into public.driver_availability (driver_id, toda_zone_id, is_online, latitude, longitude, updated_at)
select pg_temp.id(d), (select id from public.toda_zones where code = 'CAL-POB-01'), online, 14.2, 121.1, now() - age
  from (values ('b1', false, interval '49 hours'), ('b2', false, interval '47 hours'),
               ('b3', true, interval '49 hours')) v(d, online, age);
set local role authenticated;
select pg_temp.act('c1');
select is((select would_remove from public.retention_preview() where key = 'location_data'), 1::bigint,
          'the preview counts what would go');
reset role;
select is((select latitude from public.driver_availability where driver_id = pg_temp.id('b1')), 14.2::float8,
          'a preview deletes nothing');
select is(public.run_retention('location_data'), 1, 'one stale position is cleared');
select is((select latitude from public.driver_availability where driver_id = pg_temp.id('b1')), null,
          'an offline driver seen 49 hours ago has no position');
select is((select latitude from public.driver_availability where driver_id = pg_temp.id('b2')), 14.2::float8,
          '47 hours ago is kept');
select is((select latitude from public.driver_availability where driver_id = pg_temp.id('b3')), 14.2::float8,
          'a driver still online is kept');
select is(public.run_retention('location_data'), 0, 'a second run changes nothing');

-- Trip places: the hourly job reads the setting
create temporary table t as select pg_temp.trip('30 days') old, pg_temp.trip('28 days') young,
  pg_temp.trip('11 days') mid;
select is(public.purge_trip_places(), 1, 'the hourly job clears trips past 29 days');
select isnt((select pickup_label from public.trips where id = (select young from t)), 'Pickup',
            '28 days is kept');
update public.retention_settings set period = '10 days' where key = 'trip_places';
select is(public.purge_trip_places(), 2, 'a shorter setting is followed');
update public.retention_settings set enabled = false where key = 'trip_places';
update public.trips set pickup_label = 'Somewhere' where id = (select old from t);
select is(public.purge_trip_places(), 0, 'switched off, the job clears nothing');

-- Reports: 3 years after closing, closed ones only
insert into public.sos_reports (trip_id, toda_zone_id, reporter_role, reporter_display_name, toda_name,
                                reason, idempotency_key, status, updated_at)
select (select old from t), z.id, 'commuter', 'RT', 'Test', 'Synthetic ' || k, 'rt-' || k, st, now() - age
  from public.toda_zones z, (values ('old', 'resolved', interval '3 years 1 day'),
                                    ('young', 'resolved', interval '1094 days'),
                                    ('open', 'investigating', interval '4 years')) v(k, st, age)
 where z.code = 'CAL-POB-01';
insert into public.complaints (trip_id, toda_zone_id, complainant_role, complainant_display_name,
                               respondent_display_name, toda_name, category, description,
                               idempotency_key, status, updated_at)
select (select old from t), z.id, 'commuter', 'RT', 'RT driver', 'Test', 'driver_late', 'Synthetic',
       'rt-c1', 'dismissed', now() - interval '3 years 2 days'
  from public.toda_zones z where z.code = 'CAL-POB-01';
insert into public.record_archive (kind, record_id, reason)
select 'sos_report', id, 'Synthetic test' from public.sos_reports where idempotency_key = 'rt-old';
select is(public.run_retention('reports'), 0, 'switched off, no report is removed');
update public.retention_settings set enabled = true where key = 'reports';
select is(public.run_retention('reports', 1), 1, 'one batch of one');
select is(public.run_retention('reports'), 1, 'the next batch takes the rest');
select is((select string_agg(idempotency_key, ' ' order by idempotency_key) from public.sos_reports
            where idempotency_key like 'rt-%'), 'rt-open rt-young',
          'a closed report past 3 years goes; a younger or open one stays');
select is((select count(*)::integer from public.complaints where idempotency_key = 'rt-c1'), 0,
          'a closed complaint past 3 years goes');
select is((select count(*)::integer from public.record_archive where reason = 'Synthetic test'), 0,
          'and its archive entry with it');
select is(public.run_retention('reports'), 0, 'a second run removes nothing');
select is((select string_agg((metadata ->> 'count') || ' ' || (metadata ->> 'period'), ',' order by created_at, metadata ->> 'count')
             from public.admin_audit_logs where action = 'retention.run' and metadata ->> 'kind' = 'reports'),
          '1 3 years,1 3 years', 'each run that deleted something left one line with its count and period');
select is((select count(*)::integer from public.admin_audit_logs
            where action = 'retention.run' and (actor_id is not null or target_profile_id is not null)), 0,
          'retention lines name nobody');

-- Approved documents: 3 years after a newer file replaced them, never one in use
insert into public.driver_documents (driver_id, document_type, storage_path, status)
values (pg_temp.id('b1'), 'mtop_franchise', 'b1/mtop-old.jpg', 'approved'),
       (pg_temp.id('b2'), 'mtop_franchise', 'b2/mtop-only.jpg', 'approved'),
       (pg_temp.id('b3'), 'mtop_franchise', 'b3/mtop-old.jpg', 'approved');
update public.driver_documents set storage_path = replace(storage_path, 'old', 'new')
 where storage_path like '%mtop-old.jpg';
update public.driver_document_approved_files set replaced_at = now() - interval '3 years 1 day'
 where storage_path = 'b1/mtop-old.jpg';
update public.driver_document_approved_files set replaced_at = now() - interval '2 years'
 where storage_path = 'b3/mtop-old.jpg';
select ok((select replaced_at is null from public.driver_document_approved_files
            where storage_path = 'b2/mtop-only.jpg'), 'a file in use has no replacement time');
select is(public.run_retention('approved_documents'), 0, 'switched off, no approved file is queued');
update public.retention_settings set enabled = true where key = 'approved_documents';
select is(public.run_retention('approved_documents'), 1, 'one old replaced approval is queued');
select is((select reason from public.driver_document_file_cleanup where storage_path = 'b1/mtop-old.jpg'),
          'retention', 'marked as kept-period clean-up');
select is((select array_agg(storage_path) from public.claim_document_file_cleanup(50)),
          array['b1/mtop-old.jpg'], 'the clean-up function may now remove it, and only it');
select is(public.run_retention('approved_documents'), 0, 'a second run queues nothing');
select is((select document_type::text from public.driver_document_file_cleanup where storage_path = 'b1/mtop-old.jpg'),
          'mtop_franchise', 'the queued file keeps its document type');
select lives_ok($$select public.finish_document_file_cleanup(
                   (select id from public.driver_document_file_cleanup where storage_path = 'b1/mtop-old.jpg'))$$,
                'the clean-up reports the file deleted');
select is((select coalesce(actor_id::text, 'nobody') || ' ' || (metadata ->> 'document_type')
             from public.admin_audit_logs where action = 'driver_document.retention_file_deleted'),
          'nobody mtop_franchise', 'the line names no person and keeps the document type');
select is((select count(*)::integer from public.admin_audit_logs
            where action = 'driver_document.replaced_file_deleted'
              and metadata ->> 'cleanup_id' = (select id::text from public.driver_document_file_cleanup
                                                where storage_path = 'b1/mtop-old.jpg')), 0,
          'and is not logged as a replaced file the driver deleted');

set local role authenticated;
select pg_temp.act('c1');
select is((select kind || ' ' || detail from public.audit_log() where action = 'retention.setting_changed' limit 1),
          'settings location_data', 'the audit page files a retention change under settings and names the kind');
select is((select actor_name from public.audit_log() where action = 'retention.run' limit 1),
          'The system', 'a retention run reads as the system');
reset role;

select * from finish();
rollback;
