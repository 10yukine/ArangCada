-- Check an administrator's scope once per query, not once per row.
--
-- The admin policies called has_admin_scope(auth.uid(), row's zone) for every
-- row. It is SECURITY DEFINER, so Postgres cannot inline it, and a console
-- query such as "latest 100 ratings" ran it on the whole table before
-- sorting. With 60,000 ratings on a local Postgres 16 that query took about
-- 2.5 s and driver_average_ratings() about 3 s, on every dashboard snapshot.
--
-- Same rule as has_admin_scope(): an LGU administrator (active admin with no
-- TODA scope) sees every zone; a TODA administrator sees the zones in their
-- admin_scopes rows while their account is an active admin. The new form
-- evaluates is_admin() once (an InitPlan) and the caller's zones once (a
-- hashed SubPlan).
begin;

create function public.admin_toda_zone_ids()
returns setof uuid
language sql stable security definer set search_path = '' as $$
  select s.toda_zone_id
    from public.admin_scopes s
    join public.profiles p on p.id = s.admin_id
   where s.admin_id = (select auth.uid())
     and s.scope = 'toda'
     and s.toda_zone_id is not null
     and p.role = 'admin'
     and p.status = 'active'
$$;
revoke all on function public.admin_toda_zone_ids() from public, anon;
grant execute on function public.admin_toda_zone_ids() to authenticated;
comment on function public.admin_toda_zone_ids() is
  'The calling TODA administrator''s zones, for row policies. Empty for anyone else.';

alter policy trips_select_scoped_admin on public.trips
  using ((select public.is_admin((select auth.uid())))
         or toda_zone_id in (select public.admin_toda_zone_ids()));

alter policy driver_profiles_select_scoped_toda on public.driver_profiles
  using ((select public.is_admin((select auth.uid())))
         or toda_zone_id in (select public.admin_toda_zone_ids()));

alter policy trip_events_select_scoped_admin on public.trip_events
  using (exists (
    select 1 from public.trips t
     where t.id = trip_events.trip_id
       and ((select public.is_admin((select auth.uid())))
            or t.toda_zone_id in (select public.admin_toda_zone_ids()))));

alter policy sos_reports_select_reporter_or_scoped_admin on public.sos_reports
  using (reporter_id = (select auth.uid())
         or (select public.is_admin((select auth.uid())))
         or toda_zone_id in (select public.admin_toda_zone_ids()));

alter policy driver_app_feedback_select_scoped_admin on public.driver_app_feedback
  using ((select public.is_admin((select auth.uid())))
         or toda_zone_id in (select public.admin_toda_zone_ids()));

alter policy driver_documents_select_scoped_toda on public.driver_documents
  using (exists (
    select 1 from public.driver_profiles d
     where d.id = driver_documents.driver_id
       and ((select public.is_admin((select auth.uid())))
            or d.toda_zone_id in (select public.admin_toda_zone_ids()))));

alter policy driver_documents_select_admin on public.driver_documents
  using ((select public.is_admin((select auth.uid())))
         or (select dp.toda_zone_id from public.driver_profiles dp
              where dp.id = driver_documents.driver_id)
            in (select public.admin_toda_zone_ids()));

alter policy complaints_select_complainant_or_scoped_admin on public.complaints
  using (complainant_id = (select auth.uid())
         or (select public.is_admin((select auth.uid())))
         or toda_zone_id in (select public.admin_toda_zone_ids()));

alter policy trip_ratings_select_own_or_scoped_admin on public.trip_ratings
  using (rater_id = (select auth.uid())
         or (select public.is_admin((select auth.uid())))
         or toda_zone_id in (select public.admin_toda_zone_ids()));

alter policy driver_availability_select_authorized on public.driver_availability
  using (driver_id = (select auth.uid())
         or (select public.is_admin((select auth.uid())))
         or toda_zone_id in (select public.admin_toda_zone_ids())
         or exists (
           select 1 from public.trips t
            where t.driver_id = driver_availability.driver_id
              and t.rider_id = (select auth.uid())
              and t.status = any (array['accepted', 'driver_en_route', 'arrived',
                                        'in_progress', 'emergency_reported']::public.trip_status[])));

alter policy complaint_answers_scoped_admin on public.complaint_answers
  using (exists (
    select 1 from public.complaints c
     where c.id = complaint_answers.complaint_id
       and ((select public.is_admin((select auth.uid())))
            or c.toda_zone_id in (select public.admin_toda_zone_ids()))));

alter policy commuter_strikes_scoped_admin on public.commuter_strikes
  using (exists (
    select 1 from public.complaints c
     where c.id = commuter_strikes.complaint_id
       and ((select public.is_admin((select auth.uid())))
            or c.toda_zone_id in (select public.admin_toda_zone_ids()))));

commit;
