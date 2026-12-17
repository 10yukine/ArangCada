-- Exercise API permissions and real RPCs, with no production data.
begin;
select no_plan();

select ok(not exists (
  select 1 from unnest(array['anon', 'authenticated']) r
  cross join unnest(array['trips','trip_messages','ride_share_links','trip_events',
                          'driver_availability','push_tokens','sos_reports','trip_ratings',
                          'admin_audit_logs']) t
  where has_table_privilege(r, 'public.' || t, 'insert,update,delete,truncate,references,trigger')
), 'neither API role can write protected tables directly');
select ok(not exists (
  select 1 from pg_policies where schemaname='public' and tablename='trips' and cmd <> 'SELECT'
), 'a future accidental table grant cannot reopen direct booking');
select ok(not has_function_privilege('authenticated', 'public.require_eligible_rider(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.limit_trip_messages()', 'execute'),
  'internal checks are not public endpoints');

insert into auth.users (id,email,raw_user_meta_data) values
('00000000-0000-0000-0000-000000010901','limits-rider@example.test','{"display_name":"Rider","mobile_number":"+639170010901"}'),
('00000000-0000-0000-0000-000000010902','limits-driver@example.test','{"display_name":"Driver","mobile_number":"+639170010902"}'),
('00000000-0000-0000-0000-000000010903','limits-other@example.test','{"display_name":"Other","mobile_number":"+639170010903"}');
update public.profiles set phone_verified_at=now() where id::text like '%-00000001090_';
update public.profiles set role='driver' where id='00000000-0000-0000-0000-000000010902';
insert into public.driver_profiles(id,toda_zone_id,promoted_by,verification_status)
select id, (select id from public.toda_zones where code='CAL-POB-01'),
       '00000000-0000-0000-0000-000000010901', 'approved'
  from public.profiles where id='00000000-0000-0000-0000-000000010902';
insert into public.driver_documents(driver_id,document_type,storage_path,status)
select '00000000-0000-0000-0000-000000010902', dt, 'test/' || dt::text, 'approved'
  from unnest(public.driver_required_document_types()) dt;

-- A nullable rider on a retained trip must not match a different account.
insert into public.trips(rider_id,status,pickup,dropoff,idempotency_key)
values (null,'completed',st_setsrid(st_makepoint(121.165,14.215),4326),
        st_setsrid(st_makepoint(121.170,14.220),4326),'limits-orphan');
set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010901';
select throws_ok($$select public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-orphan')$$,
  '42501',null,'a retained booking key cannot return a deleted account''s trip');
select throws_ok($$select public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-stale',3,true)$$,
  '22023','Fares changed. Reopen the app and review your fare before booking.',
  'the client cannot choose a tariff that differs from server settings');

do $$
declare
  booking public.trips;
begin
  for n in 1..6 loop
    booking := public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-' || n);
    perform public.cancel_ride(booking.id);
  end loop;
end;
$$;
select throws_ok($$select public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-7')$$,
  '22023','Too many ride requests. Please wait a few minutes before booking again.',
  'cancelling immediately does not reset the booking limit');
select is((public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-6')).status::text,
  'cancelled_by_rider','a replay still returns the original row at the limit');
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010903';
select lives_ok($$select public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-other')$$,
  'a separate rider has their own budget');
reset role;
update public.trips set requested_at=now()-interval '61 seconds' where idempotency_key like 'limits-%';
set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010901';
select is((public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-7',3,false)).passenger_count,
  3, 'booking resumes after the rolling minute with the whole party in the first offer');
create temp table ride as select id from public.trips where idempotency_key='limits-7';

reset role;
update public.profiles set status='suspended' where id='00000000-0000-0000-0000-000000010901';
set local role authenticated;
select throws_ok($$select public.retry_dispatch((select id from ride))$$,
  '42501',null,'a suspended rider cannot keep searching');
select throws_ok($$select public.create_ride_share_link((select id from ride))$$,
  '42501',null,'a suspended rider cannot create a link');
reset role;
update public.profiles set status='active' where id='00000000-0000-0000-0000-000000010901';
set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010902';
select public.set_driver_availability(true,14.215,121.165);
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010901';
select is((public.retry_dispatch((select id from ride))).status::text,'driver_assigned',
  'the eligible rider can retry');
reset role;
update public.profiles set phone_verified_at=null where id='00000000-0000-0000-0000-000000010901';
set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010902';
select throws_ok($$select public.accept_ride((select id from ride))$$,
  '42501',null,'acceptance rechecks the rider verification');
reset role;
update public.profiles set phone_verified_at=now() where id='00000000-0000-0000-0000-000000010901';
update public.driver_availability set last_seen_at=now()-interval '45 seconds',updated_at=now()
 where driver_id='00000000-0000-0000-0000-000000010902';
set local role authenticated;
select public.accept_ride((select id from ride));
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010901';
select throws_ok($$select public.set_trip_passenger_count((select id from ride),4)$$,
  '22023',null,'the party size the driver accepted cannot be changed even without tiered fares');
select is((public.set_trip_passenger_count((select id from ride),3)).passenger_count,3,
  'retrying the agreed passenger count is harmless');
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010902';
select throws_ok($$select public.mark_arrived((select id from ride))$$,
  '22023',null,'an offer timestamp cannot freshen an old driver GPS reading');
select throws_ok($$select public.set_driver_availability(false,14.215,121.165)$$,
  '22023',null,'the offline call cannot submit coordinates');
select public.publish_driver_location((select id from ride),14.215,121.165,5);
select lives_ok($$select public.mark_arrived((select id from ride))$$,'a fresh fix works');
reset role;
update public.driver_documents set status='rejected', rejection_reason='Fixture document expired'
 where driver_id='00000000-0000-0000-0000-000000010902';
set local role authenticated;
select throws_ok($$select public.start_trip((select id from ride))$$,
  '42501',null,'approval withdrawn after acceptance blocks starting the ride');

-- One voice message and 29 text messages. The 31st send is blocked, but a
-- lost acknowledgement, the other participant and SOS are independent.
insert into storage.objects(bucket_id,name,metadata)
select 'trip-voice-notes',id::text || '/' || auth.uid()::text || '/00000000-0000-0000-0000-000000010911.m4a',
       '{"size":100,"mimetype":"audio/mp4"}'::jsonb from ride;
select public.send_trip_voice_message((select id from ride),'00000000-0000-0000-0000-000000010911',1000);
do $$
begin
  for n in 1..29 loop
    perform public.send_trip_message((select id from ride),'Message ' || n);
  end loop;
end;
$$;
select throws_ok($$select public.send_trip_message((select id from ride),'One more')$$,
  '22023','Too many messages. Please wait a minute before sending another.',
  'voice and text share the sender budget');
select lives_ok($$select public.send_trip_voice_message((select id from ride),'00000000-0000-0000-0000-000000010911',1000)$$,
  'a voice retry does not count twice');
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010901';
select lives_ok($$select public.send_trip_message((select id from ride),'Reply')$$,
  'the other participant can reply');
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010902';
select lives_ok($$select public.create_sos_report((select id from ride),'Safety',null,null,null,'limits-sos')$$,
  'an account at the chat limit can still send SOS');

-- Spread the requests across the wider window so the one-minute limit is
-- inactive. This also exercises the per-rider index with retained history.
reset role;
insert into public.trips(rider_id,status,pickup,dropoff,requested_at)
select '00000000-0000-0000-0000-000000010903','cancelled_by_rider',
       st_setsrid(st_makepoint(121.165,14.215),4326),st_setsrid(st_makepoint(121.170,14.220),4326),
       now()-interval '2 minutes'-n*interval '20 seconds'
  from generate_series(1,19) n;
set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000010903';
select public.cancel_ride((select id from public.trips where idempotency_key='limits-other'));
select throws_ok($$select public.request_ride(14.215,121.165,14.220,121.170,'A','B','limits-sustained')$$,
  '22023','Too many ride requests. Please wait a few minutes before booking again.',
  'the wider window also limits sustained booking churn');

reset role;
select * from finish();
rollback;
