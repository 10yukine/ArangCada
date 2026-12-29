-- pgTAP: what the mobile app needs from the server that the generated contract
-- (123, scripts/contract_rpcs.py) can't see, from Klaud's client contract
-- (klaud/evaluator-followup c8f95d9). Written by hand; checked against
-- d6128ac (4063) and ec1cac4. Access only: behaviour has its own tests.
begin;
select plan(22);

-- Ten ride steps go through one helper that takes the function name at run
-- time (supabase_ride_repository.dart, _tripAction).
select is(
  (select count(*)::integer from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname = f
      and pg_get_function_identity_arguments(p.oid) = 'p_trip_id uuid'
      and p.prorettype = 'public.trips'::regtype
      and has_function_privilege('authenticated', p.oid, 'execute')
      and not has_function_privilege('anon', p.oid, 'execute')),
  1, f || '(p_trip_id) returns the trip, signed-in users only')
  from unnest(array['accept_ride', 'decline_ride', 'expire_ride', 'cancel_ride',
    'mark_arrived', 'start_trip', 'complete_trip', 'rider_confirm_pickup',
    'rider_request_stop', 'rider_cancel_stop']) f;

select ok(has_function_privilege('anon', 'public.get_mobile_settings()', 'execute'),
          'settings load before sign-in');
select ok(has_function_privilege('authenticated', 'public.consume_place_search()', 'execute')
          and not has_function_privilege('anon', 'public.consume_place_search()', 'execute'),
          'place search spends a signed-in person''s budget only');

-- Columns read from whole rows, live streams, embedded tables or a
-- projection built at run time. The result lists any that can't be read.
create function pg_temp.unreadable(p_table text, p_columns text[]) returns text language sql as $$
  select coalesce(string_agg(c, ' '), '') from unnest(p_columns) c
   where not exists (select 1 from pg_attribute a
                      where a.attrelid = ('public.' || p_table)::regclass
                        and a.attname = c and not a.attisdropped
                        and has_column_privilege('authenticated', a.attrelid, a.attnum, 'select')) $$;
select is(pg_temp.unreadable('trips', array['id', 'status', 'rider_id', 'driver_id', 'updated_at',
  'ended_at', 'accept_by', 'completion_available_at', 'rider_confirmed_pickup_at',
  'rider_requested_stop_at', 'accepted_at', 'passenger_count', 'fare_class_at_booking',
  'app_fare_version', 'rider_display_name', 'driver_display_name', 'toda_name',
  'pickup_lat', 'pickup_lng', 'destination_lat', 'destination_lng']), '', 'the trip feed');
select is(pg_temp.unreadable('driver_availability', array['driver_id', 'is_online', 'latitude',
  'longitude', 'last_seen_at', 'updated_at']), '', 'the driver position feed');
select is(pg_temp.unreadable('trip_messages', array['id', 'trip_id', 'sender_id', 'body',
  'created_at', 'voice_path', 'voice_duration_ms']), '', 'the chat feed');
select is(pg_temp.unreadable('driver_documents', array['id', 'driver_id', 'document_type', 'status',
  'rejection_reason', 'expires_on', 'created_at', 'storage_path']), '', 'driver documents');
select is(pg_temp.unreadable('fare_class_claims', array['id', 'profile_id', 'requested_class',
  'status', 'created_at', 'rejection_reason']), '', 'discount claims');
select is(pg_temp.unreadable('toda_zones', array['name']), '', 'the TODA name beside a driver profile');

-- Direct writes: two profile fields and removing your own block. Nothing else.
select ok(has_column_privilege('authenticated', 'public.profiles', 'display_name', 'update')
          and has_column_privilege('authenticated', 'public.profiles', 'avatar_path', 'update'),
          'people can change their own name and photo');
select is((select string_agg(c, ' ') from unnest(array['role', 'status', 'fare_class',
             'phone_verified_at', 'email_confirmed_at']) c
            where has_column_privilege('authenticated', 'public.profiles', c, 'update')), null,
          'SECURITY: but not their role, status, fare class or verification');
select ok(has_table_privilege('authenticated', 'public.personal_blocks', 'delete')
          and not has_table_privilege('authenticated', 'public.personal_blocks', 'insert')
          and not has_table_privilege('authenticated', 'public.personal_blocks', 'update'),
          'blocks can be removed directly, never added or edited');

select is((select string_agg(id, ' ' order by id) from storage.buckets
            where not public and id in ('profile-photos', 'discount-eligibility-ids',
                                        'driver-documents', 'trip-voice-notes')),
          'discount-eligibility-ids driver-documents profile-photos trip-voice-notes',
          'the four file buckets exist and are private');

select * from finish();
rollback;
