-- Record keeping as settings (Joshua, Dec 28: "Mix, i guess idk").
--   location_data       driver positions of offline drivers: 48 hours
--   trip_places         trip pickup and destination: 29 days (the hourly
--                       purge-trip-places job now reads this; never more
--                       than 29 days, the map provider's limit)
--   reports             closed SOS reports and complaints: 3 years
--   approved_documents  approved driver files no longer in use: 3 years
-- Every period lives in retention_settings, changes are audited, admins can
-- preview what a run would remove, and each run works in small batches and
-- is safe to repeat. Only trip_places is switched on (as it already runs);
-- the others ship switched off and nothing new is scheduled.
--
-- Open decisions, kept open here: when the 3 years start (reports count from
-- when they were closed, approved files from when they were replaced, both
-- the later and so the safer reading); approved files on account deletion
-- (unchanged); location tied to an open safety report (that location lives
-- on the report itself and follows the reports period, never the 48 hours).

create table public.retention_settings (
  key        text primary key
               check (key in ('location_data', 'trip_places', 'reports', 'approved_documents')),
  period     interval not null,
  enabled    boolean not null default false,
  updated_by uuid references public.profiles (id) on delete set null,
  updated_at timestamptz not null default now(),
  constraint retention_settings_bounds check (
    case key
      when 'location_data' then period between interval '1 hour' and interval '30 days'
      when 'trip_places' then period between interval '1 day' and interval '29 days'
      else period between interval '1 year' and interval '10 years'
    end)
);
comment on table public.retention_settings is
  'How long each kind of record is kept. Change it with set_retention_setting, which is audited.';
alter table public.retention_settings enable row level security;
revoke all on public.retention_settings from public, anon, authenticated;
grant select on public.retention_settings to authenticated;
create policy retention_settings_admin_read on public.retention_settings
  for select to authenticated using (public.is_admin((select auth.uid())));

insert into public.retention_settings (key, period, enabled) values
  ('location_data', interval '48 hours', false),
  ('trip_places', interval '29 days', true),
  ('reports', interval '3 years', false),
  ('approved_documents', interval '3 years', false);

create function public.retention_period(p_key text)
returns interval language sql stable security definer set search_path = '' as $$
  select period from public.retention_settings where key = p_key
$$;
revoke all on function public.retention_period(text) from public, anon, authenticated;

-- Approved files remember when a newer file took their place.
alter table public.driver_document_approved_files add column replaced_at timestamptz;
alter table public.driver_document_file_cleanup
  alter column document_type drop not null,
  add column reason text not null default 'replaced'
    check (reason in ('replaced', 'retention'));

create or replace function public.queue_replaced_driver_document()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from public.driver_document_file_cleanup
   where storage_path = new.storage_path and deleted_at is null;
  update public.driver_document_approved_files
     set replaced_at = null where storage_path = new.storage_path;
  if old.storage_path is not null and old.storage_path is distinct from new.storage_path then
    update public.driver_document_approved_files
       set replaced_at = now() where storage_path = old.storage_path;
    if not found then
      insert into public.driver_document_file_cleanup
        (driver_id, document_type, storage_path, replaced_by)
      values (old.driver_id, old.document_type, old.storage_path,
              coalesce((select auth.uid()), new.driver_id))
      on conflict (storage_path) do nothing;
    end if;
  end if;
  return null;
end;
$$;

-- An approved file is handed out only when the retention run queued it.
create or replace function public.claim_document_file_cleanup(p_limit integer default 50)
returns table (id uuid, storage_path text)
language plpgsql security definer set search_path = '' as $$
begin
  return query
  with due as (
    select c.id from public.driver_document_file_cleanup c
     where c.deleted_at is null
       and (c.last_tried_at is null
            or c.last_tried_at < now()
               - least(interval '1 day', interval '1 minute' * power(2, c.attempts - 1)))
       and not exists (select 1 from public.driver_documents d
                        where d.storage_path = c.storage_path)
       and (c.reason = 'retention'
            or not exists (select 1 from public.driver_document_approved_files a
                            where a.storage_path = c.storage_path))
     order by c.queued_at
     limit greatest(1, least(p_limit, 200))
     for update skip locked
  )
  update public.driver_document_file_cleanup c
     set attempts = c.attempts + 1, last_tried_at = now()
    from due where c.id = due.id
  returning c.id, c.storage_path;
end;
$$;

-- What a run of each kind would remove now, enabled or not.
create function public.retention_due(p_key text, p_limit integer default null)
returns table (record_id text)
language sql stable security definer set search_path = '' as $$
  select x.id from (
    select a.driver_id::text id, 1 o
      from public.driver_availability a
     where p_key = 'location_data' and not a.is_online and a.latitude is not null
       and a.updated_at < now() - public.retention_period('location_data')
    union all
    select t.id::text, 2
      from public.trips t
     where p_key = 'trip_places'
       and t.requested_at < now() - least(public.retention_period('trip_places'), interval '29 days')
       and (not public.st_isempty(t.pickup) or not public.st_isempty(t.dropoff)
            or t.pickup_label <> 'Pickup' or t.destination_label <> 'Destination')
    union all
    select 'sos:' || s.id, 3
      from public.sos_reports s
     where p_key = 'reports' and s.status in ('resolved', 'dismissed')
       and s.updated_at < now() - public.retention_period('reports')
    union all
    select 'complaint:' || c.id, 4
      from public.complaints c
     where p_key = 'reports' and c.status in ('resolved', 'dismissed')
       and c.updated_at < now() - public.retention_period('reports')
    union all
    select f.storage_path, 5
      from public.driver_document_approved_files f
     where p_key = 'approved_documents' and f.replaced_at is not null
       and f.replaced_at < now() - public.retention_period('approved_documents')
       and not exists (select 1 from public.driver_documents d where d.storage_path = f.storage_path)
       and not exists (select 1 from public.driver_document_file_cleanup c
                        where c.storage_path = f.storage_path)
  ) x
  limit p_limit
$$;
revoke all on function public.retention_due(text, integer) from public, anon, authenticated;

create function public.retention_preview()
returns table (key text, enabled boolean, period interval, would_remove bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin((select auth.uid())) then
    raise exception 'Only an administrator can see this.' using errcode = '42501';
  end if;
  return query
    select s.key, s.enabled, s.period,
           (select count(*) from public.retention_due(s.key))
      from public.retention_settings s order by s.key;
end;
$$;
revoke all on function public.retention_preview() from public, anon;
grant execute on function public.retention_preview() to authenticated;

create function public.set_retention_setting(p_key text, p_period interval, p_enabled boolean)
returns public.retention_settings
language plpgsql security definer set search_path = '' as $$
declare
  v_uid constant uuid := (select auth.uid());
  v_old public.retention_settings%rowtype;
  v_new public.retention_settings%rowtype;
begin
  if not public.is_admin(v_uid) then
    raise exception 'Only an administrator can change record keeping.' using errcode = '42501';
  end if;
  select * into v_old from public.retention_settings where key = p_key for update;
  if not found then
    raise exception 'Unknown record type.' using errcode = '22023';
  end if;
  update public.retention_settings
     set period = p_period, enabled = p_enabled, updated_by = v_uid, updated_at = now()
   where key = p_key returning * into v_new;
  if v_old.period is distinct from v_new.period or v_old.enabled is distinct from v_new.enabled then
    insert into public.admin_audit_logs (actor_id, action, metadata)
    values (v_uid, 'retention.setting_changed', jsonb_build_object(
      'key', p_key, 'old_period', v_old.period::text, 'new_period', v_new.period::text,
      'old_enabled', v_old.enabled, 'new_enabled', v_new.enabled));
  end if;
  return v_new;
exception when check_violation then
  raise exception 'That period is outside what this record type allows.' using errcode = '22023';
end;
$$;
revoke all on function public.set_retention_setting(text, interval, boolean) from public, anon;
grant execute on function public.set_retention_setting(text, interval, boolean) to authenticated;

-- One batch of one kind. Does nothing while the kind is switched off.
create function public.run_retention(p_key text, p_limit integer default 500)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_limit constant integer := greatest(1, least(coalesce(p_limit, 500), 5000));
  v_ids text[];
  v_count integer := 0;
  v_more integer := 0;
begin
  if not coalesce((select enabled from public.retention_settings where key = p_key), false) then
    return 0;
  end if;
  select array_agg(record_id) into v_ids from public.retention_due(p_key, v_limit);
  if v_ids is null then
    return 0;
  end if;
  case p_key
    when 'location_data' then
      update public.driver_availability set latitude = null, longitude = null,
             accuracy_meters = null
       where driver_id::text = any (v_ids) and not is_online;
      get diagnostics v_count = row_count;
    when 'trip_places' then
      update public.trips
         set pickup_label = 'Pickup', destination_label = 'Destination',
             pickup = public.st_geomfromtext('POINT EMPTY', 4326),
             dropoff = public.st_geomfromtext('POINT EMPTY', 4326)
       where id::text = any (v_ids);
      get diagnostics v_count = row_count;
    when 'reports' then
      delete from public.sos_reports where 'sos:' || id = any (v_ids)
        and status in ('resolved', 'dismissed');
      get diagnostics v_count = row_count;
      delete from public.complaints where 'complaint:' || id = any (v_ids)
        and status in ('resolved', 'dismissed');
      get diagnostics v_more = row_count;
      v_count := v_count + v_more;
      delete from public.record_archive
       where (kind = 'sos_report' and 'sos:' || record_id = any (v_ids))
          or (kind = 'complaint' and 'complaint:' || record_id = any (v_ids));
    when 'approved_documents' then
      -- Storage files go through the clean-up queue and its Edge Function.
      insert into public.driver_document_file_cleanup (driver_id, storage_path, reason)
      select f.driver_id, f.storage_path, 'retention'
        from public.driver_document_approved_files f
       where f.storage_path = any (v_ids)
      on conflict (storage_path) do nothing;
      get diagnostics v_count = row_count;
  end case;
  return v_count;
end;
$$;
revoke all on function public.run_retention(text, integer) from public, anon, authenticated;
grant execute on function public.run_retention(text, integer) to service_role;

-- The hourly job keeps calling purge_trip_places(); it now reads the setting.
create or replace function public.purge_trip_places(
  p_age interval default null
)
returns integer
language sql
security definer
set search_path = ''
as $$
  with purged as (
    update public.trips
       set pickup_label = 'Pickup',
           destination_label = 'Destination',
           pickup = public.st_geomfromtext('POINT EMPTY', 4326),
           dropoff = public.st_geomfromtext('POINT EMPTY', 4326)
     where (select enabled from public.retention_settings where key = 'trip_places')
       and requested_at < now() - least(
             coalesce(p_age, public.retention_period('trip_places')), interval '29 days')
       and (not public.st_isempty(pickup)
            or not public.st_isempty(dropoff)
            or pickup_label <> 'Pickup'
            or destination_label <> 'Destination')
    returning 1
  )
  select count(*)::integer from purged;
$$;
