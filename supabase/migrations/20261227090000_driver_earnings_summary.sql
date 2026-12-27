begin;
-- Earnings totals for the signed-in driver, so the earnings screen no longer
-- needs every trip the driver ever drove on the phone. Same rules as the
-- screen had: a completed trip counts, its amount is final_fare less
-- system_fee in centavos rounded per trip, and a trip with no final_fare adds
-- nothing but still counts as a trip. "Today" is the window the phone passes
-- (its own local midnight to the next), so the day matches the phone's clock.
-- Security invoker: the trips_select_participant policy still decides which
-- rows the caller can see, and the driver_id filter keeps trips they rode in
-- as a rider out of it.
create or replace function public.driver_earnings_summary(
  p_day_start timestamptz,
  p_day_end timestamptz
)
returns table (
  today_centavos bigint,
  today_trips integer,
  total_centavos bigint,
  total_trips integer
)
language sql
stable
security invoker
set search_path = public, pg_temp
as $$
  select
    coalesce(sum(round((t.final_fare - t.system_fee) * 100))
      filter (where t.completed_at >= p_day_start
                and t.completed_at < p_day_end), 0)::bigint,
    (count(*) filter (where t.completed_at >= p_day_start
                        and t.completed_at < p_day_end))::integer,
    coalesce(sum(round((t.final_fare - t.system_fee) * 100)), 0)::bigint,
    count(*)::integer
  from public.trips t
  where t.driver_id = (select auth.uid())
    and t.status = 'completed';
$$;

revoke all on function public.driver_earnings_summary(timestamptz, timestamptz)
  from public, anon;
grant execute on function public.driver_earnings_summary(timestamptz, timestamptz)
  to authenticated;
commit;
