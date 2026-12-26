-- The average rating under a profile photo.
--
-- Comments stay LGU-only, and so does each single rating (see
-- 20260905030000_trip_ratings.sql). An average of one or two ratings would give
-- away who gave which, so people see theirs, or the other person's, only once
-- there are three. Administrators already read the ratings themselves.

-- Without a trip: the caller's own. With one: the other person's, for somebody
-- on that trip, and only while it is live, like the photo next to it.
create function public.average_rating(p_trip_id uuid default null)
returns table (average numeric, total integer)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_person uuid := v_uid;
begin
  if v_uid is null then
    return;
  end if;
  if p_trip_id is not null then
    select case v_uid when t.rider_id then t.driver_id else t.rider_id end
      into v_person
      from public.trips t
     where t.id = p_trip_id
       and v_uid in (t.rider_id, t.driver_id)
       and t.status in ('driver_assigned', 'accepted', 'driver_en_route',
                        'arrived', 'in_progress', 'emergency_reported');
    if v_person is null then
      return;
    end if;
  end if;
  return query
    select case when count(*) >= 3 then round(avg(r.stars), 1) end, count(*)::integer
      from public.trip_ratings r
     where r.ratee_id = v_person;
end;
$$;
revoke all on function public.average_rating(uuid) from public, anon;
grant execute on function public.average_rating(uuid) to authenticated;

-- Every driver an administrator may see. Row level security on trip_ratings
-- does the scoping: this runs as the caller.
create function public.driver_average_ratings()
returns table (driver_id uuid, average numeric, total integer)
language sql stable security invoker set search_path = '' as $$
  select r.ratee_id, round(avg(r.stars), 1), count(*)::integer
    from public.trip_ratings r
   where r.rater_role = 'commuter' and r.ratee_id is not null
     and r.rater_id is distinct from (select auth.uid())
   group by r.ratee_id
$$;
revoke all on function public.driver_average_ratings() from public, anon;
grant execute on function public.driver_average_ratings() to authenticated;
