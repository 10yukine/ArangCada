-- Drivers send in their own documents (evaluators' request, 26 Dec 2026).
--
-- Until now only an administrator could add a driver's document, so the LGU
-- scanned every page. A driver may now upload a photo of their own papers. It
-- arrives as 'pending' like any other and counts for nothing until an
-- administrator approves it. The console path stays for drivers who cannot.
--
-- Renewing early must not cost a driver their work: replacing an approved
-- document leaves the approved copy good until its own expiry, or 30 days,
-- whichever is sooner, while the new one waits for review.
alter table public.driver_documents
  add column expires_on date,
  add column earlier_valid_until date,
  add column sent_by_driver boolean not null default false;

comment on column public.driver_documents.expires_on is
  'Expiry printed on the document, entered by whoever sent it. Null when it has none or nobody recorded it.';
comment on column public.driver_documents.earlier_valid_until is
  'The approved copy this one replaced still counts until this date, so an early renewal does not stop a driver working.';

-- Calamba's date, not the server's. The two differ for eight hours a day.
create function public.today_in_manila()
returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Manila')::date
$$;
revoke all on function public.today_in_manila() from public, anon;
grant execute on function public.today_in_manila() to authenticated, service_role;

create function public.driver_document_counts(p_document public.driver_documents)
returns boolean language sql stable set search_path = '' as $$
  select (p_document.status = 'approved'
          and (p_document.expires_on is null
               or p_document.expires_on >= public.today_in_manila()))
      or coalesce(p_document.earlier_valid_until >= public.today_in_manila(), false)
$$;
revoke all on function public.driver_document_counts(public.driver_documents)
  from public, anon, authenticated;

-- Same rule as 20261005031020, with the document test above in place of
-- "status is approved".
do $$
declare
  v_func constant regprocedure := 'public.can_driver_go_online(uuid)'::regprocedure;
  v_anchor constant text := 'and doc.status = ''approved''';
  v_definition text := pg_get_functiondef(v_func);
begin
  if (length(v_definition) - length(replace(v_definition, v_anchor, '')))
     <> length(v_anchor) then
    raise exception 'can_driver_go_online changed; review the self-upload migration';
  end if;
  execute replace(v_definition, v_anchor, 'and public.driver_document_counts(doc)');
end;
$$;

-- Whoever approves a licence approves the date on it.
create function public.settle_driver_document()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'approved' then
    new.earlier_valid_until := null;
    if new.document_type = 'drivers_license' and new.expires_on is not null then
      update public.driver_profiles
         set license_expires_on = new.expires_on, updated_at = now()
       where id = new.driver_id
         and license_expires_on is distinct from new.expires_on;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.settle_driver_document() from public, anon, authenticated;
create trigger driver_document_settle
  before update of status on public.driver_documents
  for each row execute function public.settle_driver_document();

-- A file an administrator puts in is a new document with no history.
create function public.reset_replaced_driver_document()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.storage_path is distinct from old.storage_path and not new.sent_by_driver then
    new.expires_on := null;
    new.earlier_valid_until := null;
  end if;
  return new;
end;
$$;
revoke all on function public.reset_replaced_driver_document() from public, anon, authenticated;
create trigger driver_document_replaced
  before update of storage_path on public.driver_documents
  for each row execute function public.reset_replaced_driver_document();

do $$
declare
  v_func constant regprocedure :=
    'public.admin_upsert_driver_document(uuid,public.document_type,text)'::regprocedure;
  v_anchor constant text := 'set storage_path = excluded.storage_path,';
  v_definition text := pg_get_functiondef(v_func);
begin
  if (length(v_definition) - length(replace(v_definition, v_anchor, '')))
     <> length(v_anchor) then
    raise exception 'admin_upsert_driver_document changed; review the self-upload migration';
  end if;
  execute replace(v_definition, v_anchor, v_anchor || ' sent_by_driver = false,');
end;
$$;

-- ---------------------------------------------------------------------------
-- Storage: a driver writes into their own folder only, a bounded number of
-- times a day, and only while their account is in good standing.
-- ---------------------------------------------------------------------------
create function public.can_send_own_driver_document(p_name text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
      from public.driver_profiles d
      join public.profiles p on p.id = d.id
     where d.id = (select auth.uid()) and p.role = 'driver' and p.status = 'active'
  )
  and p_name ~ ('^' || (select auth.uid())::text
    || '/(drivers_license|mtop_franchise|toda_membership|or_cr|barangay_clearance|vehicle_photo)'
    || '-[0-9]{10,16}\.(jpg|png|webp|pdf)$')
  and (
    select count(*) from storage.objects o
     where o.bucket_id = 'driver-documents'
       and (storage.foldername(o.name))[1] = (select auth.uid())::text
       and o.created_at > now() - interval '1 day'
  ) < 30
$$;
revoke all on function public.can_send_own_driver_document(text) from public, anon;
grant execute on function public.can_send_own_driver_document(text) to authenticated;

create policy driver_documents_photos_insert_own
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'driver-documents' and public.can_send_own_driver_document(name)
  );

-- ---------------------------------------------------------------------------
create function public.submit_driver_document(
  p_document_type public.document_type,
  p_storage_path text,
  p_expires_on date default null
)
returns public.driver_documents
language plpgsql security definer set search_path = '' as $$
declare
  v_uid constant uuid := (select auth.uid());
  v_old public.driver_documents%rowtype;
  v_new public.driver_documents%rowtype;
  v_today constant date := public.today_in_manila();
  v_keep date;
begin
  perform 1 from public.driver_profiles d
    join public.profiles p on p.id = d.id
   where d.id = v_uid and p.role = 'driver' and p.status = 'active'
     for update of d;
  if not found then
    raise exception 'Only an active driver account can send in documents.'
      using errcode = '42501';
  end if;
  if p_storage_path is null
     or p_storage_path not like v_uid::text || '/' || p_document_type::text || '-%'
     or p_storage_path like '%..%'
     or not exists (select 1 from storage.objects o
                     where o.bucket_id = 'driver-documents' and o.name = p_storage_path) then
    raise exception 'That file was not received. Send it again.' using errcode = '22023';
  end if;
  if p_document_type in ('drivers_license', 'or_cr') and p_expires_on is null then
    raise exception 'Enter the expiry date printed on the document.' using errcode = '22023';
  end if;
  if p_expires_on < v_today then
    raise exception 'That document has already expired. Send in the renewed one.'
      using errcode = '22023';
  end if;
  if p_expires_on > v_today + 3653 then
    raise exception 'Check the expiry date. It is more than ten years away.'
      using errcode = '22023';
  end if;

  select * into v_old from public.driver_documents
   where driver_id = v_uid and document_type = p_document_type for update;
  if v_old.storage_path = p_storage_path then
    return v_old; -- the same file sent twice after a dropped reply
  end if;
  v_keep := v_old.earlier_valid_until;
  if v_old.status = 'approved' then
    v_keep := least(coalesce(v_old.expires_on, v_today + 30), v_today + 30);
  end if;

  insert into public.driver_documents
    (driver_id, document_type, storage_path, status, expires_on, sent_by_driver)
  values (v_uid, p_document_type, p_storage_path, 'pending', p_expires_on, true)
  on conflict (driver_id, document_type) do update
    set storage_path = excluded.storage_path, status = 'pending',
        expires_on = excluded.expires_on, earlier_valid_until = v_keep,
        sent_by_driver = true,
        reviewed_by = null, reviewed_at = null, rejection_reason = null
  returning * into v_new;

  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (v_uid, 'driver_document.sent_by_driver', v_uid,
    jsonb_build_object('document_id', v_new.id, 'document_type', p_document_type));
  return v_new;
end;
$$;
revoke all on function public.submit_driver_document(public.document_type, text, date)
  from public, anon;
grant execute on function public.submit_driver_document(public.document_type, text, date)
  to authenticated;
comment on function public.submit_driver_document(public.document_type, text, date) is
  'A driver sends in or renews one of their own documents. Always pending: only admin_review_driver_document approves.';
