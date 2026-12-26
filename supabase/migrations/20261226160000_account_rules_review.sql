-- What a separate review of 20261226130000 and 20261226140000 asked for.

-- A driver can send a newer photo while an administrator looks at the last one.
-- The answer now names the file it was about.
create function public.admin_review_driver_file(
  p_document_id uuid, p_storage_path text, p_approve boolean, p_rejection_reason text default null)
returns public.driver_documents
language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.driver_documents
    where id = p_document_id and storage_path = p_storage_path for update;
  if not found then
    raise exception 'A newer file has arrived. Open the driver again and review that one.'
      using errcode = '22023';
  end if;
  -- Checks the administrator, their TODA and the reason.
  return public.admin_review_driver_document(p_document_id, p_approve, p_rejection_reason);
end;
$$;
revoke all on function public.admin_review_driver_file(uuid, text, boolean, text) from public, anon;
grant execute on function public.admin_review_driver_file(uuid, text, boolean, text) to authenticated;

-- The pop-up can be on two screens. The second press must not undo what
-- somebody already did with the report. False when the report was not new.
create function public.acknowledge_new_sos(p_report_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin((select auth.uid())) then
    raise exception 'Only an LGU administrator can acknowledge a report.' using errcode = '42501';
  end if;
  perform 1 from public.sos_reports where id = p_report_id and status = 'new' for update;
  if not found then
    return false;
  end if;
  perform public.update_sos_status(p_report_id, 'acknowledged', 'Acknowledged from the SOS pop-up.');
  return true;
end;
$$;
revoke all on function public.acknowledge_new_sos(uuid) from public, anon;
grant execute on function public.acknowledge_new_sos(uuid) to authenticated;

-- Suspended accounts and commuters with strikes: every one for the LGU, and
-- for a TODA administrator only the drivers of that TODA.
create function public.account_flags()
returns table (profile_id uuid, suspended boolean, suspended_until timestamptz,
               strikes integer, needs_review boolean)
language sql stable security definer set search_path = '' as $$
  with me as (
    select (select auth.uid()) as id, public.is_admin((select auth.uid())) as lgu
  ), counted as (
    select s.rider_id, count(*)::integer as strikes
      from public.commuter_strikes s, public.account_rule_settings r
     where s.status = 'standing' and s.created_at > now() - make_interval(days => r.strike_window_days)
     group by s.rider_id
  )
  select p.id, p.status = 'suspended', p.suspended_until, coalesce(c.strikes, 0),
         coalesce(c.strikes >= r.strikes_to_review, false)
    from public.profiles p
    cross join me
    cross join public.account_rule_settings r
    left join counted c on c.rider_id = p.id
    left join public.driver_profiles d on d.id = p.id
   where (p.status = 'suspended' or c.strikes > 0)
     and (me.lgu or (d.id is not null and public.has_admin_scope(me.id, d.toda_zone_id)))
$$;
revoke all on function public.account_flags() from public, anon;
grant execute on function public.account_flags() to authenticated;

create or replace function public.set_account_rules(
  p_unpaid_fare_hours integer, p_damage_hours integer, p_strikes_to_review integer)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin((select auth.uid())) then
    raise exception 'Only an LGU administrator can change these rules.' using errcode = '42501';
  end if;
  if p_unpaid_fare_hours is null or p_damage_hours is null or p_strikes_to_review is null then
    raise exception 'Fill in all three numbers.' using errcode = '22023';
  end if;
  if p_unpaid_fare_hours not between 0 and 72 or p_damage_hours not between 0 and 72 then
    raise exception 'An automatic pause can last up to 72 hours. Suspend the account for longer.'
      using errcode = '22023';
  end if;
  update public.account_rule_settings
     set pause_hours = pause_hours || jsonb_build_object(
           'unpaid_fare', p_unpaid_fare_hours, 'damaged_vehicle_non_emergency', p_damage_hours),
         strikes_to_review = p_strikes_to_review,
         updated_by = (select auth.uid()), updated_at = now()
   where id;
  insert into public.admin_audit_logs (actor_id, action, metadata)
  values ((select auth.uid()), 'account_rules.updated', jsonb_build_object(
    'unpaid_fare_hours', p_unpaid_fare_hours, 'damage_hours', p_damage_hours,
    'strikes_to_review', p_strikes_to_review));
end;
$$;
