-- A trip's updated_at must never move backwards. It is stamped with now(),
-- the start time of the writing transaction, so a cancel that started before
-- an accept but committed after it left the final row (cancelled) with an
-- earlier time than the row it replaced (accepted). Apps that keep the newer
-- of two rows by updated_at (build 4067 does) then kept the accepted row and
-- stayed on a cancelled ride.
--
-- Only when the new time is earlier than the stored one, it becomes the stored
-- time plus 1 microsecond. Equal or later times are left exactly as written,
-- so an update that keeps updated_at (place clean-up on closed trips) still
-- doesn't move it.

create function public.trips_updated_at_forward()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.updated_at < old.updated_at then
    new.updated_at := old.updated_at + interval '1 microsecond';
  end if;
  return new;
end;
$$;
revoke all on function public.trips_updated_at_forward() from public, anon, authenticated;
create trigger trips_02_updated_at_forward
  before update on public.trips
  for each row execute function public.trips_updated_at_forward();
