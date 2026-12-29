-- An SOS for a short time after a trip ends (Joshua, Dec 29: "Allow 10 minutes").
--
-- Until now create_sos_report refused a report once the trip was completed or
-- cancelled, so someone dropped off early, or who felt unsafe right after
-- getting out, could not report from the app.
--
-- * trips.ended_at records when a trip reached completed, cancelled_by_rider,
--   cancelled_by_driver or no_driver_available. A trigger sets it on that
--   status change and keeps it fixed afterwards, so later edits (place
--   clean-up, receipts) can't move the window. updated_at is not used for this
--   because those edits do move it. Trips that ended before this migration
--   have no ended_at and stay closed; there is no backfill.
-- * sos_after_trip_window() holds the 10 minutes in one place.
-- * create_sos_report accepts a report inside the window for a completed
--   trip, or one cancelled by either side once a driver was assigned; trip
--   participants only; one such report per person per trip (a unique index,
--   so two sends at once can't make two); a reason is still required. A
--   report made during the trip doesn't count against it. A retry with the
--   same key returns the saved report, as before, even after the window.
-- * sos_reports.after_trip marks those reports for administrators.
-- * Two sends with one key at the same moment now both get the saved report
--   instead of a unique-key error.

alter table public.trips add column ended_at timestamptz;
comment on column public.trips.ended_at is
  'When the trip reached an end status. Set by trips_record_end; never moves.';

create function public.trips_record_end()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status in ('completed', 'cancelled_by_rider', 'cancelled_by_driver',
                    'no_driver_available')
     and old.status is distinct from new.status
     and old.ended_at is null then
    new.ended_at := now();
  else
    new.ended_at := old.ended_at;
  end if;
  return new;
end;
$$;
revoke all on function public.trips_record_end() from public, anon, authenticated;
create trigger trips_01_record_end
  before update on public.trips
  for each row execute function public.trips_record_end();

create function public.sos_after_trip_window()
returns interval language sql immutable set search_path = '' as $$
  select interval '10 minutes'
$$;
comment on function public.sos_after_trip_window() is
  'How long after a trip ends its rider or driver can still send one SOS.';
revoke all on function public.sos_after_trip_window() from public, anon, authenticated;


alter table public.sos_reports add column after_trip boolean not null default false;
comment on column public.sos_reports.after_trip is
  'Sent in the short window after the trip ended, not during a live ride.';
create unique index sos_reports_one_after_trip
  on public.sos_reports (trip_id, reporter_id) where after_trip;

create or replace function public.create_sos_report(p_trip_id uuid, p_reason text, p_lat double precision, p_lng double precision, p_accuracy_meters double precision, p_idempotency_key text)
 RETURNS sos_reports
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_trip public.trips%rowtype;
  v_report public.sos_reports%rowtype;
  v_reporter public.profiles%rowtype;
  v_after_trip boolean;
begin
  if nullif(trim(coalesce(p_idempotency_key, '')), '') is null
     or char_length(p_idempotency_key) > 128 then
    raise exception 'an SOS idempotency key is required'
      using errcode = '22023';
  end if;

  select * into v_report from public.sos_reports
   where idempotency_key = p_idempotency_key;

  if found then
    if v_report.reporter_id is distinct from auth.uid() or v_report.trip_id <> p_trip_id then
      raise exception 'that SOS key belongs to another report'
        using errcode = '42501';
    end if;
    return v_report;
  end if;

  select * into v_trip from public.trips where id = p_trip_id;
  if not found or (auth.uid() is distinct from v_trip.rider_id and auth.uid() is distinct from v_trip.driver_id) then
    raise exception 'only an active trip participant can send an SOS'
      using errcode = '42501';
  end if;

  if v_trip.status in (
    'driver_assigned', 'accepted', 'driver_en_route',
    'arrived', 'in_progress', 'emergency_reported'
  ) then
    v_after_trip := false;
  elsif v_trip.status in ('completed', 'cancelled_by_rider', 'cancelled_by_driver')
        and v_trip.driver_id is not null
        and v_trip.ended_at is not null
        and clock_timestamp() < v_trip.ended_at + public.sos_after_trip_window() then
    -- A short window after the ride ends (Joshua, Dec 29: "Allow 10 minutes").
    v_after_trip := true;
  else
    raise exception 'SOS reports require an active assigned trip'
      using errcode = '22023';
  end if;

  if nullif(trim(coalesce(p_reason, '')), '') is null
     or char_length(trim(p_reason)) > 300 then
    raise exception 'a safety-report reason is required'
      using errcode = '22023';
  end if;

  if (p_lat is null) <> (p_lng is null)
     or (p_lat is not null and p_lat not between -90 and 90)
     or (p_lng is not null and p_lng not between -180 and 180)
     or (p_accuracy_meters is not null
          and not (p_accuracy_meters >= 0 and p_accuracy_meters < 100000)) then
    raise exception 'an SOS location must contain one valid latitude/longitude snapshot'
      using errcode = '22023';
  end if;

  select * into v_reporter from public.profiles where id = auth.uid();

  begin
    insert into public.sos_reports (
      trip_id, toda_zone_id, reporter_id, reporter_role,
      reporter_display_name, driver_display_name, toda_name, reason,
      latitude, longitude, accuracy_meters, idempotency_key, after_trip
    )
    values (
      p_trip_id,
      v_trip.toda_zone_id,
      v_reporter.id,
      case when v_reporter.id = v_trip.driver_id then 'driver' else 'commuter' end,
      v_reporter.display_name,
      v_trip.driver_display_name,
      v_trip.toda_name,
      trim(p_reason),
      p_lat,
      p_lng,
      p_accuracy_meters,
      p_idempotency_key,
      v_after_trip
    )
    on conflict (idempotency_key) do nothing
    returning * into v_report;
  exception when unique_violation then
    -- Only sos_reports_one_after_trip can still clash here.
    raise exception 'one SOS per person is accepted after a trip ends'
      using errcode = '22023';
  end;

  if not found then
    -- The same key arrived twice at once: return the report the other
    -- request saved, after the same ownership check as a retry.
    select * into v_report from public.sos_reports
     where idempotency_key = p_idempotency_key;
    if v_report.reporter_id is distinct from auth.uid() or v_report.trip_id <> p_trip_id then
      raise exception 'that SOS key belongs to another report'
        using errcode = '42501';
    end if;
    return v_report;
  end if;

  insert into public.trip_events (trip_id, actor_id, event_type, metadata)
  values (p_trip_id, auth.uid(), 'safety.sos_reported',
          case when v_after_trip then '{"after_trip": true}'::jsonb else '{}'::jsonb end);

  return v_report;
end;
$$
