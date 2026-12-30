-- Race fix S1 (Dec 29 race check). A second administrator working from an
-- old screen could set an escalated SOS back to acknowledged and erase its
-- note. update_sos_status and update_complaint_status now take, last and
-- optional, the updated_at the administrator saw (p_expected_updated_at).
-- When it is given and the locked row has changed since, the change is
-- refused (22023) and nothing is written. Without it they behave as before,
-- so the published admin site keeps working. The old three-argument
-- versions are dropped, so there is one of each.

do $$
declare
  v_sos text := pg_get_functiondef('public.update_sos_status(uuid,text,text)'::regprocedure);
  v_complaint text := pg_get_functiondef('public.update_complaint_status(uuid,text,text)'::regprocedure);
  v_sos_sig constant text := 'update_sos_status(p_report_id uuid, p_status text, p_note text)';
  v_sos_check constant text := '      using errcode = ''P0002'';
  end if;
';
  v_c_sig constant text := 'update_complaint_status(p_complaint_id uuid, p_status text, p_note text)';
  v_c_check constant text := '    raise exception ''complaint review is restricted to the assigned TODA or LGU''
      using errcode = ''42501'';
  end if;
';
  v_part text;
begin
  foreach v_part in array array[v_sos_sig, v_sos_check] loop
    if (length(v_sos) - length(replace(v_sos, v_part, ''))) <> length(v_part) then
      raise exception 'update_sos_status changed; review the stale-report migration';
    end if;
  end loop;
  foreach v_part in array array[v_c_sig, v_c_check] loop
    if (length(v_complaint) - length(replace(v_complaint, v_part, ''))) <> length(v_part) then
      raise exception 'update_complaint_status changed; review the stale-report migration';
    end if;
  end loop;

  v_sos := replace(v_sos, v_sos_sig,
    'update_sos_status(p_report_id uuid, p_status text, p_note text, p_expected_updated_at timestamptz default null)');
  v_sos := replace(v_sos, v_sos_check, v_sos_check || '  if p_expected_updated_at is not null
     and v_report.updated_at is distinct from p_expected_updated_at then
    raise exception ''Another administrator changed this report. Check it again before you change it.''
      using errcode = ''22023'';
  end if;
');
  v_complaint := replace(v_complaint, v_c_sig,
    'update_complaint_status(p_complaint_id uuid, p_status text, p_note text, p_expected_updated_at timestamptz default null)');
  v_complaint := replace(v_complaint, v_c_check, v_c_check || '  if p_expected_updated_at is not null
     and v_complaint.updated_at is distinct from p_expected_updated_at then
    raise exception ''Another administrator changed this report. Check it again before you change it.''
      using errcode = ''22023'';
  end if;
');

  drop function public.update_sos_status(uuid, text, text);
  drop function public.update_complaint_status(uuid, text, text);
  execute v_sos;
  execute v_complaint;
end;
$$;

revoke all on function public.update_sos_status(uuid, text, text, timestamptz) from public, anon;
revoke all on function public.update_complaint_status(uuid, text, text, timestamptz) from public, anon;
grant execute on function public.update_sos_status(uuid, text, text, timestamptz) to authenticated, service_role;
grant execute on function public.update_complaint_status(uuid, text, text, timestamptz) to authenticated, service_role;
