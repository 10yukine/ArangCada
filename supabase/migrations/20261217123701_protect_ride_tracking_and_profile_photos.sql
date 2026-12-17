-- An offer can be declined or time out. Only an accepted match opens the
-- driver's live position to a rider and the participants' current photos.
alter policy driver_availability_select_authorized on public.driver_availability
using (
  driver_id = (select auth.uid())
  or public.has_admin_scope((select auth.uid()), toda_zone_id)
  or exists (
    select 1 from public.trips t
     where t.driver_id = driver_availability.driver_id
       and t.rider_id = (select auth.uid())
       and t.status in ('accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported')
  )
);

create or replace function public.trip_counterpart_avatar_path(p_trip_id uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select p.avatar_path
    from public.trips t
    join public.profiles p on p.id = case
      when t.rider_id = auth.uid() then t.driver_id
      when t.driver_id = auth.uid() then t.rider_id
    end
   where t.id = p_trip_id
     and t.status in ('accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported')
     and split_part(p.avatar_path, '/', 1) = p.id::text;
$$;

-- Older uploads can still exist in the same folder. Sharing a photo does
-- not authorize listing or signing every object the other person uploaded.
alter policy profile_photos_select_trip_counterpart on storage.objects
using (
  bucket_id = 'profile-photos' and exists (
    select 1 from public.trips t
     where (t.rider_id = (select auth.uid()) or t.driver_id = (select auth.uid()))
       and t.status in ('accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported')
       and storage.objects.name = public.trip_counterpart_avatar_path(t.id)
  )
);

-- Serialize creation and revocation on the same trip, including when there
-- is no link yet. Reopening the share sheet never extends a link's lifetime.
create or replace function public.create_ride_share_link(p_trip_id uuid)
returns text language plpgsql security definer set search_path = ''
as $$
declare
  v_trip public.trips%rowtype;
  v_token text;
begin
  select * into v_trip from public.trips
   where id = p_trip_id and rider_id = auth.uid() for update;
  if not found then
    raise exception 'that trip does not belong to you' using errcode = '42501';
  end if;
  perform public.require_eligible_rider(v_trip.rider_id);
  if v_trip.status not in ('requested', 'searching_driver', 'driver_assigned',
                           'accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported') then
    raise exception 'this trip has already ended' using errcode = '22023';
  end if;

  update public.ride_share_links set revoked_at = now()
   where trip_id = p_trip_id and revoked_at is null
     and created_at <= now() - interval '12 hours';
  select token into v_token from public.ride_share_links
   where trip_id = p_trip_id and created_by = auth.uid() and revoked_at is null
   order by created_at desc limit 1;
  if found then
    return v_token;
  end if;

  if exists (
    select 1 from public.ride_share_links
     where trip_id = p_trip_id and created_at > now() - interval '1 minute'
     offset 5
  ) then
    raise exception 'please wait a minute before creating another link' using errcode = '22023';
  end if;

  insert into public.ride_share_links (trip_id, created_by)
  values (p_trip_id, v_trip.rider_id) returning token into v_token;
  insert into public.trip_events (trip_id, actor_id, event_type, metadata)
  values (p_trip_id, v_trip.rider_id, 'ride.share_link_created', '{}'::jsonb);
  return v_token;
end;
$$;

create or replace function public.revoke_ride_share_link(p_trip_id uuid)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  -- Revocation stays available after suspension or a lapse in verification.
  perform 1 from public.trips where id = p_trip_id and rider_id = auth.uid() for update;
  if not found then
    -- Zero means an authorized retry found sharing already stopped. A
    -- different account must not receive that same success indication.
    raise exception 'that trip does not belong to you' using errcode = '42501';
  end if;
  update public.ride_share_links set revoked_at = now()
   where trip_id = p_trip_id and revoked_at is null;
  get diagnostics v_count = row_count;
  if v_count > 0 then
    insert into public.trip_events (trip_id, actor_id, event_type, metadata)
    values (p_trip_id, auth.uid(), 'ride.share_link_revoked', '{}'::jsonb);
  end if;
  return v_count;
end;
$$;

-- Keep the response shape for old tracking pages. The map only needs the
-- driver's location, never either endpoint of the rider's route. Reveal no
-- driver identity or GPS before acceptance, even if the offer has expired
-- and neither phone has closed it yet.
create or replace function public.ride_share_view(p_token text)
returns table (
  status text, pickup_label text, destination_label text,
  driver_display_name text, driver_body_number text, toda_name text,
  pickup_lat double precision, pickup_lng double precision,
  destination_lat double precision, destination_lng double precision,
  driver_lat double precision, driver_lng double precision,
  position_updated_at timestamptz, requested_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select t.status::text, null::text, null::text,
         case when dp.id is not null then t.driver_display_name end,
         dp.body_number, t.toda_name, null::double precision, null::double precision,
         null::double precision, null::double precision, da.latitude, da.longitude,
         least(da.updated_at, da.last_seen_at), t.requested_at
    from public.ride_share_links l
    join public.trips t on t.id = l.trip_id and t.rider_id = l.created_by
    left join public.driver_profiles dp on dp.id = t.driver_id
      and t.status in ('accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported')
    left join public.driver_availability da on da.driver_id = dp.id
   where l.token = p_token and l.revoked_at is null
     and l.created_at > now() - interval '12 hours'
     and t.status in ('requested', 'searching_driver', 'driver_assigned',
                      'accepted', 'driver_en_route', 'arrived', 'in_progress', 'emergency_reported');
$$;

revoke all on function public.create_ride_share_link(uuid), public.revoke_ride_share_link(uuid),
  public.trip_counterpart_avatar_path(uuid) from public, anon;
grant execute on function public.create_ride_share_link(uuid), public.revoke_ride_share_link(uuid),
  public.trip_counterpart_avatar_path(uuid) to authenticated;
revoke all on function public.ride_share_view(text) from public;
grant execute on function public.ride_share_view(text) to anon, authenticated;
