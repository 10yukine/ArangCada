-- Archive and restore, and one audit log for the console.
--
-- ARCHIVE. Archiving takes a record off the console's daily lists. Nothing is
-- copied, changed or deleted, so restoring only removes the mark. Each mark
-- says until when the record is meant to be kept: three years. No job deletes
-- anything on that day; a person decides. The app's own shorter rules (trip
-- places, account deletion, abandoned sign-ups) keep running as they are, also
-- on archived records.
--
-- AUDIT LOG. Administrator actions (admin_audit_logs) and booking steps
-- (trip_events) were already recorded. Signing in and out was not. Reports,
-- ratings and new accounts are rows with a time of their own, so they are read
-- from where they are instead of being written twice.

create table public.record_archive (
  kind text not null check (kind in ('driver', 'complaint', 'sos_report', 'rating')),
  record_id uuid not null,
  reason text not null check (char_length(trim(reason)) between 3 and 300),
  archived_by uuid references public.profiles (id) on delete set null,
  archived_at timestamptz not null default now(),
  keep_until date not null default ((now() at time zone 'Asia/Manila')::date + interval '3 years')::date,
  -- Archiving a driver suspends the account. What it was before, for restoring.
  was_active boolean,
  suspension_end timestamptz,
  primary key (kind, record_id)
);
create index record_archive_archived_by_idx on public.record_archive (archived_by);
comment on table public.record_archive is
  'Records taken off the daily lists. The record itself stays where it is. Written only by archive_record and restore_record.';
alter table public.record_archive enable row level security;
revoke all on public.record_archive from public, anon, authenticated;

create function public.archive_record(p_kind text, p_record_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_status text;
  v_end timestamptz;
begin
  if not public.is_admin(v_uid) then
    raise exception 'Only an LGU administrator can archive a record.' using errcode = '42501';
  end if;
  if char_length(trim(coalesce(p_reason, ''))) not between 3 and 300 then
    raise exception 'Say why in 3 to 300 characters.' using errcode = '22023';
  end if;

  if p_kind = 'driver' then
    select p.status::text, p.suspended_until into v_status, v_end
      from public.profiles p join public.driver_profiles d on d.id = p.id
     where p.id = p_record_id for update of p;
    if v_status is null then
      raise exception 'This driver no longer exists.' using errcode = 'P0002';
    end if;
    if exists (select 1 from public.trips where driver_id = p_record_id
                and status in ('driver_assigned', 'accepted', 'driver_en_route', 'arrived',
                               'in_progress', 'emergency_reported')) then
      raise exception 'This driver is on a trip. Archive them once it has ended.' using errcode = '55000';
    end if;
    if exists (select 1 from public.record_archive where kind = 'driver' and record_id = p_record_id) then
      return; -- another administrator was first
    end if;
    -- Before the mark, which closes the account to status changes.
    if v_status = 'active' then
      perform public.admin_set_profile_status(p_record_id, 'suspended', 'Archived: ' || trim(p_reason));
    end if;
    update public.profiles set suspended_until = null where id = p_record_id;
  elsif p_kind = 'complaint' then
    select status into v_status from public.complaints where id = p_record_id;
  elsif p_kind = 'sos_report' then
    select status into v_status from public.sos_reports where id = p_record_id;
  elsif p_kind = 'rating' then
    select 'resolved' into v_status from public.trip_ratings where id = p_record_id;
  else
    raise exception 'This kind of record cannot be archived.' using errcode = '22023';
  end if;
  if p_kind <> 'driver' and (v_status is null or v_status not in ('resolved', 'dismissed')) then
    raise exception 'Resolve or dismiss the report first.' using errcode = '55000';
  end if;

  insert into public.record_archive (kind, record_id, reason, archived_by, was_active, suspension_end)
  values (p_kind, p_record_id, trim(p_reason), v_uid,
          case when p_kind = 'driver' then v_status = 'active' end, v_end)
  on conflict do nothing;
  if not found then
    return; -- another administrator was first
  end if;
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, reason, metadata)
  values (v_uid, 'record.archived', case when p_kind = 'driver' then p_record_id end, trim(p_reason),
          jsonb_build_object('kind', p_kind, 'record_id', p_record_id));
end;
$$;

-- A console that has not reloaded yet may still list the driver.
create function public.refuse_archived_status_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.record_archive where kind = 'driver' and record_id = new.id) then
    raise exception 'This driver is archived. Restore them first.' using errcode = '55000';
  end if;
  return new;
end;
$$;
create trigger profiles_refuse_archived_status_change
  before update of status, suspended_until on public.profiles
  for each row execute function public.refuse_archived_status_change();

create function public.restore_record(p_kind text, p_record_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_mark public.record_archive%rowtype;
begin
  if not public.is_admin(v_uid) then
    raise exception 'Only an LGU administrator can restore a record.' using errcode = '42501';
  end if;
  delete from public.record_archive where kind = p_kind and record_id = p_record_id
    returning * into v_mark;
  if not found then
    return; -- already restored
  end if;
  if p_kind = 'driver' then
    if v_mark.was_active or v_mark.suspension_end <= now() then
      perform public.admin_set_profile_status(p_record_id, 'active', 'Restored from the archive.');
    else
      update public.profiles set suspended_until = v_mark.suspension_end where id = p_record_id;
    end if;
  end if;
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (v_uid, 'record.restored', case when p_kind = 'driver' then p_record_id end,
          jsonb_build_object('kind', p_kind, 'record_id', p_record_id));
end;
$$;

-- What the console leaves out of its lists, and shows on its archive page. A
-- TODA administrator gets their own TODA's, to leave out.
create function public.archived_records()
returns table (kind text, record_id uuid, title text, toda_name text, reason text,
               archived_by_name text, archived_at timestamptz, keep_until date)
language sql stable security definer set search_path = '' as $$
  select a.kind, a.record_id, r.title, z.name, a.reason, coalesce(b.display_name, 'Deleted account'),
         a.archived_at, a.keep_until
    from public.record_archive a
    join lateral (
      select p.display_name as title, d.toda_zone_id as zone
        from public.driver_profiles d join public.profiles p on p.id = d.id
       where a.kind = 'driver' and d.id = a.record_id
      union all
      select c.complainant_display_name || ' about ' || c.respondent_display_name, c.toda_zone_id
        from public.complaints c where a.kind = 'complaint' and c.id = a.record_id
      union all
      select 'SOS from ' || s.reporter_display_name, s.toda_zone_id
        from public.sos_reports s where a.kind = 'sos_report' and s.id = a.record_id
      union all
      select t.rater_display_name || ' rated ' || t.ratee_display_name, t.toda_zone_id
        from public.trip_ratings t where a.kind = 'rating' and t.id = a.record_id
    ) r on true
    left join public.toda_zones z on z.id = r.zone
    left join public.profiles b on b.id = a.archived_by
   where public.is_admin((select auth.uid())) or public.has_admin_scope((select auth.uid()), r.zone)
   order by a.archived_at desc
$$;

-- As one value: the API cuts a list after 1,000 rows, and a driver missing from
-- this one would be back in the daily list.
create function public.archived_records_json()
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(r) order by r.archived_at desc), '[]'::jsonb)
    from public.archived_records() r
$$;

-- A driver who deletes their account takes the mark along.
create function public.forget_archived_driver()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from public.record_archive where kind = 'driver' and record_id = old.id;
  return old;
end;
$$;
create trigger driver_profiles_forget_archived after delete on public.driver_profiles
  for each row execute function public.forget_archived_driver();

-- ---------------------------------------------------------------------------
-- Signing in and out
-- ---------------------------------------------------------------------------
-- The sign-in service keeps one row per session: made at sign-in, removed at
-- sign-out. No address or device name is kept, only whether it was a browser.
create function public.log_session()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_row auth.sessions%rowtype;
begin
  if tg_op = 'INSERT' then v_row := new; else v_row := old; end if;
  begin
    if exists (select 1 from public.profiles where id = v_row.user_id) then
      insert into public.admin_audit_logs (actor_id, action, metadata)
      values (v_row.user_id,
              case tg_op when 'INSERT' then 'account.signed_in' else 'account.signed_out' end,
              jsonb_build_object('from', case when v_row.user_agent like 'Mozilla%' then 'browser' else 'app' end));
    end if;
  exception when others then
    null; -- a log line is never worth a failed sign-in
  end;
  return null;
end;
$$;
create trigger log_session after insert or delete on auth.sessions
  for each row execute function public.log_session();

create index if not exists admin_audit_logs_created_idx on public.admin_audit_logs (created_at desc, id desc);
create index if not exists trip_events_created_idx on public.trip_events (created_at desc, id desc);

-- ---------------------------------------------------------------------------
-- One list, newest first
-- ---------------------------------------------------------------------------
-- Names are looked up when the list is read. The log itself holds none, so a
-- deleted account leaves none behind.
create function public.audit_log(
  p_kind text default null, p_search text default null,
  p_before timestamptz default null, p_before_id uuid default null, p_limit integer default 50)
returns table (id uuid, at timestamptz, kind text, action text, actor_name text, actor_role text,
               target_name text, detail text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if not public.is_admin((select auth.uid())) then
    raise exception 'Only an LGU administrator can read the audit log.' using errcode = '42501';
  end if;
  return query
  with entries as (
    select l.id, l.created_at as at,
           case
             when l.action like 'account.%' then 'sign_ins'
             when l.action like any (array['driver_document.%', 'fare_class_claim.%']) then 'documents'
             when l.action like any (array['complaint.%', 'safety.%']) then 'reports'
             when l.action like any (array['account_rules.%', 'evaluation.%']) then 'settings'
             when l.action like 'ride.%' then 'bookings'
             else 'accounts'
           end as kind,
           l.action, l.actor_id, null::text as actor_copy, l.target_profile_id as target_id,
           null::text as target_copy,
           coalesce(l.reason, l.metadata ->> 'from', l.metadata ->> 'document_type', l.metadata ->> 'kind') as detail
      from public.admin_audit_logs l
    union all
    select e.id, e.created_at,
           case when e.event_type like 'ride.%' then 'bookings' else 'reports' end,
           e.event_type, e.actor_id, null,
           case when e.actor_id = t.rider_id then t.driver_id else t.rider_id end, null,
           concat_ws(', ', t.toda_name,
             case when e.event_type = 'ride.completed' and t.final_fare is not null
                  then 'PHP ' || to_char(t.final_fare, 'FM999990.00') || ' ' || coalesce(t.payment_method, 'cash') end,
             e.metadata ->> 'reason')
      from public.trip_events e join public.trips t on t.id = e.trip_id
     where e.event_type <> 'ride.destination_radius_entered'
    union all
    select c.id, c.created_at, 'reports', 'complaint.filed', c.complainant_id, c.complainant_display_name,
           c.respondent_id, c.respondent_display_name, c.category
      from public.complaints c
    union all
    select r.id, r.created_at, 'reports', 'rating.given', r.rater_id, r.rater_display_name,
           r.ratee_id, r.ratee_display_name, r.stars || ' of 5 stars'
      from public.trip_ratings r
    union all
    select p.id, p.created_at, 'accounts', 'account.created', p.id, null, null, null, p.role::text
      from public.profiles p
  )
  select x.id, x.at, x.kind, x.action,
         coalesce(a.display_name, x.actor_copy,
           case when x.action in ('ride.expired', 'ride.no_driver_available', 'profile.unsuspend')
                then 'The system' else 'Deleted account' end),
         a.role::text, coalesce(t.display_name, x.target_copy), x.detail
    from entries x
    left join public.profiles a on a.id = x.actor_id
    left join public.profiles t on t.id = x.target_id
   where (p_kind is null or x.kind = p_kind)
     and (p_before is null or (x.at, x.id) < (p_before, coalesce(p_before_id, '00000000-0000-0000-0000-000000000000')))
     and (coalesce(trim(p_search), '') = ''
          or strpos(lower(concat_ws(' ', a.display_name, x.actor_copy, t.display_name, x.target_copy)),
                    lower(trim(p_search))) > 0)
   order by x.at desc, x.id desc
   limit least(greatest(coalesce(p_limit, 50), 1), 200);
end;
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'archive_record(text, uuid, text)', 'restore_record(text, uuid)', 'archived_records()',
    'archived_records_json()',
    'audit_log(text, text, timestamptz, uuid, integer)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end;
$$;
revoke all on function public.refuse_archived_status_change() from public, anon, authenticated;
revoke all on function public.log_session() from public, anon, authenticated;
revoke all on function public.forget_archived_driver() from public, anon, authenticated;
