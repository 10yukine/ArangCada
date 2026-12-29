-- Readiness plan B4. Deleting an account clears trips.driver_id or rider_id
-- (ON DELETE SET NULL), so the other person on a trip that just ended lost
-- the after-trip SOS that 20261229130000 gives them: create_sos_report needs
-- a driver on the trip, and the app needs both people on the row.
--
-- delete_account now refuses, through its existing 55000 message, while the
-- after-trip SOS window is open on a trip this person shared. Build 4063
-- already shows that message on its delete-account screen. The wait is
-- sos_after_trip_window() (10 minutes) from trips.ended_at, the same rule as
-- create_sos_report. Trips that ended before 20261229130000 have no ended_at
-- and never hold a deletion up.
--
-- Other ways an id is cleared: deleting the auth user from the Supabase
-- dashboard or the admin API bypasses delete_account. That is an operator
-- action, recorded in the runbook as "don't delete a user within 10 minutes
-- of a ride". Nothing else in the schema clears trips.rider_id or driver_id.

do $$
declare
  v_func constant regprocedure := 'public.delete_account(uuid)'::regprocedure;
  v_anchor constant text := 'raise exception ''Finish or cancel your current ride before deleting your account.''
      using errcode = ''55000'';
  end if;';
  v_definition text := pg_get_functiondef(v_func);
begin
  if (length(v_definition) - length(replace(v_definition, v_anchor, '')))
     <> length(v_anchor) then
    raise exception 'delete_account changed; review the SOS-window deletion migration';
  end if;
  execute replace(v_definition, v_anchor, v_anchor || '
  if exists (
    select 1 from public.trips
     where (rider_id = p_user_id or driver_id = p_user_id)
       and status in (''completed'', ''cancelled_by_rider'', ''cancelled_by_driver'')
       and rider_id is not null and driver_id is not null
       and ended_at is not null
       and clock_timestamp() < ended_at + public.sos_after_trip_window()
  ) then
    raise exception ''Your last ride ended a few minutes ago. To keep its safety report open for both of you, you can delete your account 10 minutes after the ride ends.''
      using errcode = ''55000'';
  end if;');
end;
$$;
