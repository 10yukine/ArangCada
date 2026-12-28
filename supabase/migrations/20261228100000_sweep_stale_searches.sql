-- Close searches nobody is watching.
--
-- 20261227100000 closes a search older than dispatch_give_up_at() on its
-- next retry_dispatch call, which only the rider's phone makes. A rider whose
-- app was killed or went offline left the trip searching (or offered to a
-- driver who never answered) until the app came back, and the unique index
-- trips_one_active_per_rider kept that rider from booking again. Every five
-- minutes this closes such trips the same way retry_dispatch does.
begin;

create function public.close_stale_searches()
returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_count integer := 0;
  v_trip public.trips%rowtype;
begin
  for v_trip in
    select * from public.trips
     where status in ('requested', 'searching_driver', 'driver_assigned')
       and clock_timestamp() >= public.dispatch_give_up_at(requested_at)
       and (status <> 'driver_assigned' or accept_by < clock_timestamp())
     for update skip locked
  loop
    update public.trips
       set status = 'no_driver_available', updated_at = now()
     where id = v_trip.id;
    insert into public.trip_events (trip_id, actor_id, event_type, metadata)
    values (v_trip.id, v_trip.rider_id, 'ride.no_driver_available',
            jsonb_build_object('reason', 'search_too_old', 'by', 'sweep'));
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.close_stale_searches() from public, anon, authenticated;
grant execute on function public.close_stale_searches() to service_role;
comment on function public.close_stale_searches() is
  'Closes searches past dispatch_give_up_at() that no phone is retrying. Run by pg_cron every 5 minutes.';

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.unschedule('close-stale-searches')
      where exists (select 1 from cron.job where jobname = 'close-stale-searches');
    perform cron.schedule('close-stale-searches', '*/5 * * * *',
      $cron$select public.close_stale_searches()$cron$);
  end if;
end;
$$;

commit;
