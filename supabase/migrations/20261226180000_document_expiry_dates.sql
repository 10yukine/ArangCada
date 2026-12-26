-- Expiry dates for papers an administrator uploads, and notices before a date.

-- The administrator reads the date off the file on screen, so the call names
-- that file, like a review does.
create function public.admin_set_document_expiry(
  p_document_id uuid, p_storage_path text, p_expires_on date)
returns public.driver_documents
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_document public.driver_documents%rowtype;
begin
  select * into v_document from public.driver_documents
   where id = p_document_id and storage_path = p_storage_path for update;
  if not found then
    raise exception 'A newer file has arrived. Open the driver again and check that one.'
      using errcode = '22023';
  end if;
  if not exists (select 1 from public.driver_profiles d
                  where d.id = v_document.driver_id and public.has_admin_scope(v_uid, d.toda_zone_id)) then
    raise exception 'Only the assigned TODA or the LGU can change this document.' using errcode = '42501';
  end if;
  if p_expires_on is null
     or p_expires_on not between public.today_in_manila() - 3653 and public.today_in_manila() + 3653 then
    raise exception 'Check the expiry date.' using errcode = '22023';
  end if;

  update public.driver_documents set expires_on = p_expires_on
   where id = p_document_id returning * into v_document;
  -- An approved licence is already on the driver's record. One still waiting
  -- gets there when it is approved.
  if v_document.document_type = 'drivers_license' and v_document.status = 'approved' then
    update public.driver_profiles set license_expires_on = p_expires_on, updated_at = now()
     where id = v_document.driver_id and license_expires_on is distinct from p_expires_on;
  end if;
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (v_uid, 'driver_document.expiry_set', v_document.driver_id,
          jsonb_build_object('document_id', v_document.id, 'document_type', v_document.document_type));
  return v_document;
end;
$$;
revoke all on function public.admin_set_document_expiry(uuid, text, date) from public, anon;
grant execute on function public.admin_set_document_expiry(uuid, text, date) to authenticated;

-- A licence or an OR/CR is approved together with its date.
create or replace function public.admin_review_driver_file(
  p_document_id uuid, p_storage_path text, p_approve boolean, p_rejection_reason text default null)
returns public.driver_documents
language plpgsql security definer set search_path = '' as $$
declare
  v_document public.driver_documents%rowtype;
begin
  select * into v_document from public.driver_documents
    where id = p_document_id and storage_path = p_storage_path for update;
  if not found then
    raise exception 'A newer file has arrived. Open the driver again and review that one.'
      using errcode = '22023';
  end if;
  if p_approve and v_document.expires_on is null
     and v_document.document_type in ('drivers_license', 'or_cr') then
    raise exception 'Enter the expiry date before you approve this document.' using errcode = '22023';
  end if;
  -- Checks the administrator, their TODA and the reason.
  return public.admin_review_driver_document(p_document_id, p_approve, p_rejection_reason);
end;
$$;

-- ---------------------------------------------------------------------------
-- Phone notices 30 days, 7 days and 1 day ahead, and once after the date.
-- ---------------------------------------------------------------------------
-- One row per notice, so a missed or repeated run neither skips nor repeats.
create table public.document_expiry_notices (
  driver_id uuid not null references public.profiles (id) on delete cascade,
  document_type public.document_type not null,
  expires_on date not null,
  days_ahead integer not null check (days_ahead in (30, 7, 1, -1)),
  sent_at timestamptz not null default now(),
  primary key (driver_id, document_type, expires_on, days_ahead)
);
alter table public.document_expiry_notices enable row level security;
revoke all on public.document_expiry_notices from public, anon, authenticated;

create function public.send_document_expiry_notices()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_today constant date := public.today_in_manila();
  v_row record;
  v_secret text;
  v_net constant boolean := exists (select 1 from pg_catalog.pg_extension where extname = 'pg_net');
  v_sent integer := 0;
begin
  if v_net then
    select decrypted_secret into v_secret from vault.decrypted_secrets
     where name = 'fcm_webhook_secret' limit 1;
    if v_secret is null then
      -- Nothing would arrive, so nothing may count as sent.
      raise exception 'fcm_webhook_secret is missing from the vault';
    end if;
  end if;
  for v_row in
    with papers as (
      select d.driver_id, d.document_type,
             case when d.status = 'approved' then
               -- A licence approved before documents had dates has its date here.
               coalesce(d.expires_on,
                        case when d.document_type = 'drivers_license' then r.license_expires_on end)
             -- The earlier paper counts until then, while a renewed one waits or
             -- after it was turned down.
             else d.earlier_valid_until end as expires_on
        from public.driver_documents d
        join public.driver_profiles r on r.id = d.driver_id
        join public.profiles p on p.id = d.driver_id
       where p.status = 'active' and p.role = 'driver'
    )
    insert into public.document_expiry_notices (driver_id, document_type, expires_on, days_ahead)
    select driver_id, document_type, expires_on,
           case when expires_on < v_today then -1
                when expires_on <= v_today + 1 then 1
                when expires_on <= v_today + 7 then 7
                else 30 end
      from papers
     where expires_on <= v_today + 30
    on conflict do nothing
    returning driver_id, document_type, expires_on
  loop
    v_sent := v_sent + 1;
    if v_net then
      execute 'select net.http_post($1, body := $2, headers := $3)'
        using 'https://zzcqyhtizvkuhrpfneth.supabase.co/functions/v1/dispatch_fcm',
              jsonb_build_object('record', jsonb_build_object(
                'status', 'document_expiring', 'driver_id', v_row.driver_id,
                'document_type', v_row.document_type, 'days_left', v_row.expires_on - v_today,
                'waiting', exists (select 1 from public.driver_documents d
                                    where d.driver_id = v_row.driver_id
                                      and d.document_type = v_row.document_type
                                      and d.status = 'pending'))),
              jsonb_build_object('Content-Type', 'application/json',
                                 'x-webhook-secret', v_secret);
    end if;
  end loop;
  return v_sent;
end;
$$;
revoke all on function public.send_document_expiry_notices() from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.unschedule('document-expiry-notices')
      where exists (select 1 from cron.job where jobname = 'document-expiry-notices');
    -- 9 AM in Manila.
    perform cron.schedule('document-expiry-notices', '0 1 * * *',
      $cron$select public.send_document_expiry_notices()$cron$);
  end if;
end;
$$;
