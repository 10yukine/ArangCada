-- A phone can call the Data API without running any of the Flutter screens.
-- Keep the client read policies, but require the RPCs for all trip writes.
drop policy if exists trips_insert_own on public.trips;
revoke insert, update, delete, truncate, references, trigger on
  public.trips, public.trip_events, public.trip_messages, public.ride_share_links,
  public.driver_availability, public.push_tokens, public.sos_reports,
  public.trip_ratings, public.admin_audit_logs
  from public, anon, authenticated;

-- Preserve grants for intended admin edits and the profile column grants.
revoke truncate, references, trigger on
  public.profiles, public.driver_profiles, public.driver_documents,
  public.fare_class_claims, public.fare_matrix, public.fare_discount_brackets,
  public.admin_invites, public.driver_invites, public.dispatch_settings,
  public.toda_zones, public.toda_members, public.complaints, public.otp_send_log
  from public, anon, authenticated;

-- Internal triggers are never API endpoints.
revoke execute on function public.handle_new_user(), public.sync_profile_email(),
  public.sync_profile_phone_verified(), public.driver_documents_check_completion(),
  public.enforce_driver_document_availability(), public.trips_fcm_webhook()
  from public, anon, authenticated;

create index trips_rider_requested_at_idx on public.trips (rider_id, requested_at);

-- Match request_ride's eligibility (including its narrower admin exception).
-- Used from the privileged dispatch routines only. Recheck after waiting for
-- any concurrent change to the rider. An underway ride can still finish.
create function public.require_eligible_rider(p_rider_id uuid)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  perform 1 from public.profiles p
   where p.id = p_rider_id and p.status = 'active'
     and p.role in ('commuter', 'admin')
     and (p.phone_verified_at is not null or (p.role = 'commuter' and p.is_internal_tester))
   for share;
  if not found then
    raise exception 'an active verified commuter account is required'
      using errcode = '42501';
  end if;
end;
$$;
revoke all on function public.require_eligible_rider(uuid) from public, anon, authenticated;

-- Match TripChatGroup.retained and the voice-note policy. A cancelled
-- ride has no completed_at, which must not give it an unlimited window.
alter policy trip_messages_select_participant on public.trip_messages
using (exists (
  select 1 from public.trips t
   where t.id = trip_messages.trip_id
     and ((select auth.uid()) = t.rider_id or (select auth.uid()) = t.driver_id)
     and (t.status in ('accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported')
          or (t.status = 'completed' and t.completed_at >= now() - interval '30 days'))
));

-- Keep the deployed dispatch, fare, pilot and safety logic. As with the
-- staged fare migration, abort on drift instead of silently skipping a guard.
do $$
declare
  patch record;
  definition text;
begin
  for patch in select * from (values
    -- Account deletion can leave a trip with a null rider. A replay key
    -- alone must never be sufficient to read the old trip.
    ('public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer)'::regprocedure,
     $old$v_trip.rider_id <> v_rider.id$old$,
     $new$v_trip.rider_id is distinct from v_rider.id$new$),

    -- The setting used by the fare trigger must stay fixed until commit.
    ('public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer)'::regprocedure,
     $old$  if p_passenger_count is null and (select app_fare_enabled$old$,
     $new$  perform 1 from public.mobile_settings where id for share;
  if p_passenger_count is null and (select app_fare_enabled$new$),

    -- request_ride already holds the rider row FOR UPDATE. Count committed
    -- bookings after the replay check and before reserving a driver. A
    -- cancellation doesn't reset the budget. Never rate-limit cancellation.
    ('public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer)'::regprocedure,
     $old$  if p_pickup_lat is null or p_pickup_lng is null$old$,
     $new$  if exists (
    select 1 from public.trips
     where rider_id = v_rider.id and requested_at > now() - interval '1 minute'
     offset 5
  ) or exists (
    select 1 from public.trips
     where rider_id = v_rider.id and requested_at > now() - interval '10 minutes'
     offset 19
  ) then
    raise exception 'Too many ride requests. Please wait a few minutes before booking again.'
      using errcode = '22023';
  end if;

  if p_pickup_lat is null or p_pickup_lng is null$new$),

    ('public.retry_dispatch(uuid)'::regprocedure,
     $old$v_trip.rider_id <> auth.uid()$old$,
     $new$auth.uid() is null or v_trip.rider_id is distinct from auth.uid()$new$),
    ('public.retry_dispatch(uuid)'::regprocedure,
     $old$  v_radius_m := public.dispatch_radius_m(v_trip.requested_at);$old$,
     $new$  perform public.require_eligible_rider(v_trip.rider_id);
  v_radius_m := public.dispatch_radius_m(v_trip.requested_at);$new$),

    -- Older phones send the count separately during dispatch. Preserve that
    -- path up to acceptance, and make same-count retries a read-only no-op.
    ('public.set_trip_passenger_count(uuid,integer)'::regprocedure,
     $old$  if v_trip.status not in ('requested', 'searching_driver', 'driver_assigned', 'accepted') then$old$,
     $new$  if p_passenger_count = v_trip.passenger_count then
    return v_trip;
  end if;
  if v_trip.status not in ('requested', 'searching_driver', 'driver_assigned') then$new$),

    ('public.accept_ride(uuid)'::regprocedure,
     $old$  if not public.can_driver_go_online(v_trip.driver_id)$old$,
     $new$  perform public.require_eligible_rider(v_trip.rider_id);
  if not public.can_driver_go_online(v_trip.driver_id)$new$),

    ('public.start_trip(uuid)'::regprocedure,
     $old$  update public.trips$old$,
     $new$  perform public.require_eligible_rider(v_trip.rider_id);
  if not public.can_driver_go_online(v_trip.driver_id) then
    raise exception 'the driver is no longer eligible to start this trip'
      using errcode = '42501';
  end if;

  update public.trips$new$),

    -- Assignment, cancellation and suspension also update updated_at.
    -- They cannot turn an old driver fix into proof of proximity.
    ('public.mark_arrived(uuid)'::regprocedure,
     $old$a.updated_at >= clock_timestamp() - interval '30 seconds'$old$,
     $new$least(a.updated_at, a.last_seen_at) >= clock_timestamp() - interval '30 seconds'$new$),
    ('public.complete_trip(uuid)'::regprocedure,
     $old$a.updated_at >= clock_timestamp() - interval '30 seconds'$old$,
     $new$least(a.updated_at, a.last_seen_at) >= clock_timestamp() - interval '30 seconds'$new$),
    ('public.rider_reached_destination(uuid,double precision,double precision,double precision)'::regprocedure,
     $old$select updated_at into v_updated_at$old$,
     $new$select least(updated_at, last_seen_at) into v_updated_at$new$),
    ('public.complete_trip(uuid)'::regprocedure,
     $old$v_location.updated_at < clock_timestamp()$old$,
     $new$least(v_location.updated_at, v_location.last_seen_at) < clock_timestamp()$new$),

    -- Going offline isn't an alternate way to submit trip coordinates.
    ('public.set_driver_availability(boolean,double precision,double precision)'::regprocedure,
     $old$  if p_online then$old$,
     $new$  if p_online is null or (not p_online and (p_lat is not null or p_lng is not null)) then
    raise exception 'going offline does not accept a location' using errcode = '22023';
  end if;
  if p_online then$new$),

    -- Serialize text sends with completion and voice sends. Voice already
    -- takes this lock and returns successful retries before inserting.
    ('public.send_trip_message(uuid,text)'::regprocedure,
     $old$from public.trips where id = p_trip_id;$old$,
     $new$from public.trips where id = p_trip_id for update;$new$),

    -- The report returns a transcript to its author. It must not reveal a
    -- conversation that the participant can no longer read directly.
    ('public.report_trip_chat(uuid,text,boolean)'::regprocedure,
     $old$  if p_consent is distinct from true then$old$,
     $new$  if auth.uid() is null or not (
    v_trip.status in ('accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported')
    or (v_trip.status = 'completed' and coalesce(v_trip.completed_at >= now() - interval '30 days', false))
  ) then
    raise exception 'trip chat is unavailable' using errcode = '42501';
  end if;

  if p_consent is distinct from true then$new$)
  ) as edits(func,anchor,replacement)
  loop
    definition := pg_get_functiondef(patch.func);
    if length(definition) - length(replace(definition, patch.anchor, '')) <> length(patch.anchor) then
      raise exception 'Unexpected definition for %, review ride hardening migration', patch.func;
    end if;
    execute replace(definition, patch.anchor, patch.replacement);
  end loop;
end;
$$;

-- Current phones send both party size and the policy they reviewed in one
-- call. Older phones may omit the new argument. This is an assertion only:
-- pricing always comes from the locked server settings, never this flag.
-- Preserve retries of existing keys by checking after the replay branch.
do $$
declare
  definition text := pg_get_functiondef(
    'public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer)'::regprocedure);
  signature constant text := 'p_passenger_count integer DEFAULT NULL::integer)';
  anchor constant text := '  if p_pickup_lat is null or p_pickup_lng is null';
begin
  if length(definition) - length(replace(definition, signature, '')) <> length(signature)
     or length(definition) - length(replace(definition, anchor, '')) <> length(anchor) then
    raise exception 'Unexpected request_ride definition, review the reviewed-fare guard';
  end if;
  definition := replace(definition, signature,
    'p_passenger_count integer DEFAULT NULL::integer, p_expected_app_fare boolean DEFAULT NULL)');
  definition := replace(definition, anchor, $guard$  if p_expected_app_fare is not null and
     p_expected_app_fare is distinct from (select app_fare_enabled from public.mobile_settings where id) then
    raise exception 'Fares changed. Reopen the app and review your fare before booking.' using errcode = '22023';
  end if;

$guard$ || anchor);
  drop function public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer);
  execute definition;
  revoke execute on function public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer,boolean)
    from public, anon;
  grant execute on function public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer,boolean)
    to authenticated, service_role;
end;
$$;

-- Text and voice share one budget per sender. Both RPCs hold the trip row
-- lock. The existing (trip_id, created_at) index bounds the recent scan.
create function public.limit_trip_messages()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if exists (
    select 1 from public.trip_messages
     where trip_id = new.trip_id and sender_id = new.sender_id
       and created_at > now() - interval '1 minute'
     offset 29
  ) then
    raise exception 'Too many messages. Please wait a minute before sending another.'
      using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function public.limit_trip_messages() from public, anon, authenticated;
create trigger trip_messages_limit before insert on public.trip_messages
  for each row execute function public.limit_trip_messages();
