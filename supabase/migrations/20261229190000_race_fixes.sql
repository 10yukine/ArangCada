-- Race fixes from the Dec 29 race check (Joshua: "check all race conditions";
-- scripts/race_checks/README.md). Each patch works on the function's current
-- text and stops if that text isn't what this file expects.
-- S2 create_sos_report: a resend that loses the race on the after-trip index
--    now gets the caller's own saved report for that key and trip, not 22023.
-- S3 request_ride: the rider's profile is locked FOR NO KEY UPDATE, so a
--    cancel followed at once by a new booking can't deadlock.
-- S4 delete_account: the person's driver_availability row is locked before the
--    profile, in the same order dispatch uses, so the two can't deadlock.
-- S5 submit_trip_rating: two ratings sent at once give the existing "already
--    rated" 22023 instead of a unique-key error.

create function pg_temp.patch(p_func regprocedure, p_old text[], p_new text[], p_label text)
returns void language plpgsql as $$
declare
  v text := pg_get_functiondef(p_func);
begin
  for i in 1 .. array_length(p_old, 1) loop
    if (length(v) - length(replace(v, p_old[i], ''))) <> length(p_old[i]) then
      raise exception '% changed; review the race-fix migration', p_label;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  execute v;
end;
$$;

select pg_temp.patch(
  'public.create_sos_report(uuid,text,double precision,double precision,double precision,text)'::regprocedure,
  array[E'exception when unique_violation then\n'],
  array[E'exception when unique_violation then\n    select * into v_report from public.sos_reports\n     where idempotency_key = p_idempotency_key and reporter_id = auth.uid() and trip_id = p_trip_id;\n    if found then\n      return v_report;\n    end if;\n'],
  'create_sos_report');

do $$
declare
  v_func constant regprocedure :=
    'public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer,boolean)'::regprocedure;
  v text := pg_get_functiondef(v_func);
  v_new text := regexp_replace(v, 'where id = auth.uid\(\)\s+for update;', 'where id = auth.uid() for no key update;');
begin
  if v_new = v or (length(v_new) - length(replace(v_new, 'for no key update', ''))) <> length('for no key update') then
    raise exception 'request_ride changed; review the race-fix migration';
  end if;
  execute v_new;
end;
$$;

select pg_temp.patch('public.delete_account(uuid)'::regprocedure,
  array[E'begin\n  select * into v_profile'],
  array[E'begin\n  perform 1 from public.driver_availability where driver_id = p_user_id for update;\n  select * into v_profile'],
  'delete_account');

select pg_temp.patch('public.submit_trip_rating(uuid,integer,text)'::regprocedure,
  array[E'  insert into public.trip_ratings (', E'  returning * into v_rating;\n'],
  array[E'  begin\n  insert into public.trip_ratings (',
        E'  returning * into v_rating;\n  exception when unique_violation then\n    raise exception ''you have already rated this trip'' using errcode = ''22023'';\n  end;\n'],
  'submit_trip_rating');
