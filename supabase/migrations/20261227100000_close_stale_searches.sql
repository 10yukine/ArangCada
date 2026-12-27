begin;
-- A search the rider's phone stopped retrying (app closed, phone asleep) used
-- to stay open with no end. When the phone came back hours later, its next
-- retry ran the wide search and could hand a driver a ride the rider had long
-- given up on. retry_dispatch now closes a search that is still open after
-- give_up_after_seconds (15 minutes by default) as no_driver_available, with
-- no driver assigned, and the rider can book again.
--
-- The staged search itself is unchanged: initial_radius_m first, then
-- widened_radius_m once widen_after_seconds have passed, and
-- no_driver_available when the wide search finds nobody. The cutoff never
-- comes before the wide search has had its turn: it is at least
-- widen_after_seconds plus 300 seconds, however an admin sets either value.

alter table public.dispatch_settings
  add column give_up_after_seconds integer not null default 900,
  add constraint dispatch_settings_give_up_after_seconds_range
    check (give_up_after_seconds between 300 and 7200);

comment on column public.dispatch_settings.give_up_after_seconds is
  'A search still open this long after the request is closed as '
  'no_driver_available on its next retry. Never earlier than '
  'widen_after_seconds + 300, whatever this holds.';

-- The moment a search requested at p_since stops being retried.
create function public.dispatch_give_up_at(p_since timestamptz)
returns timestamptz
language sql
stable
security definer
set search_path to ''
as $$
  select p_since + make_interval(secs => greatest(
           s.give_up_after_seconds, s.widen_after_seconds + 300))
    from public.dispatch_settings s
   where s.id;
$$;
revoke all on function public.dispatch_give_up_at(timestamptz) from public, anon;
grant execute on function public.dispatch_give_up_at(timestamptz)
  to authenticated, service_role;

-- Patch the current definition, as the earlier hardening migrations do, so
-- the rider eligibility, pair-block and driver freshness checks stay as they
-- are. The anchor must appear exactly once.
do $$
declare
  v_func regprocedure := 'public.retry_dispatch(uuid)'::regprocedure;
  v_anchor text := '  v_radius_m := public.dispatch_radius_m(v_trip.requested_at);';
  v_definition text := pg_get_functiondef(v_func);
begin
  if (length(v_definition) - length(replace(v_definition, v_anchor, '')))
     <> length(v_anchor) then
    raise exception '% changed; review the stale search migration', v_func;
  end if;
  execute replace(v_definition, v_anchor, '  if clock_timestamp() >= public.dispatch_give_up_at(v_trip.requested_at) then
    -- Nobody retried this search for too long. Close it rather than hand a
    -- driver a ride the rider may have given up on.
    update public.trips
       set status = ''no_driver_available'', updated_at = now()
     where id = v_trip.id
     returning * into v_trip;

    insert into public.trip_events (trip_id, actor_id, event_type, metadata)
    values (v_trip.id, v_trip.rider_id, ''ride.no_driver_available'',
            jsonb_build_object(''reason'', ''search_too_old''));
    return v_trip;
  end if;

' || v_anchor);
end;
$$;
commit;
