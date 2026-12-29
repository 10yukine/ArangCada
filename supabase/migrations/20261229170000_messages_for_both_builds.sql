-- Readiness plan M1. Build 4063 has no "Reports and blocks" screen, so a
-- paused rider on that build was sent to a screen they don't have. The
-- message now works for both builds. (The matching push text for an expired
-- document is in supabase/functions/dispatch_fcm.)

do $$
declare
  v_func constant regprocedure := 'public.refuse_paused_rider()'::regprocedure;
  v_definition text := pg_get_functiondef(v_func);
  v_old constant text := 'Open Reports and blocks in Profile to see why or to dispute it.';
  v_new constant text := 'To see why or to dispute it, open Reports and blocks in Profile on the latest ArangCada app, or ask your TODA office.';
begin
  if (length(v_definition) - length(replace(v_definition, v_old, ''))) <> length(v_old) then
    raise exception 'refuse_paused_rider changed; review the message migration';
  end if;
  execute replace(v_definition, v_old, v_new);
end;
$$;
