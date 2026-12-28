-- Replaced driver document files that were never approved are deleted;
-- every file that was ever approved is kept, renewals included (Joshua,
-- Dec 28: "only delete replaced photos. keep approved ones since it might be
-- needed for when officials look for it").
--
-- Storage cannot be cleaned from SQL, so a replacement only queues the old
-- file here, in the same transaction that saves the new one. The
-- cleanup_replaced_documents Edge Function then removes queued files through
-- the Storage API, retries failures and records each deletion in the audit
-- log. Account deletion is unchanged (it is a retention decision).

create table public.driver_document_approved_files (
  storage_path text primary key,
  driver_id    uuid not null references public.profiles (id) on delete cascade,
  approved_at  timestamptz not null default now()
);
comment on table public.driver_document_approved_files is
  'Every driver document file that was ever approved. These are never deleted as replaced files.';
alter table public.driver_document_approved_files enable row level security;
revoke all on public.driver_document_approved_files from public, anon, authenticated;

insert into public.driver_document_approved_files (storage_path, driver_id, approved_at)
select storage_path, driver_id, coalesce(reviewed_at, created_at)
  from public.driver_documents
 where status = 'approved'
on conflict do nothing;

create table public.driver_document_file_cleanup (
  id            uuid primary key default gen_random_uuid(),
  driver_id     uuid not null references public.profiles (id) on delete cascade,
  document_type public.document_type not null,
  storage_path  text not null unique,
  replaced_by   uuid references public.profiles (id) on delete set null,
  queued_at     timestamptz not null default now(),
  attempts      integer not null default 0,
  last_tried_at timestamptz,
  last_error    text,
  deleted_at    timestamptz
);
comment on table public.driver_document_file_cleanup is
  'Replaced driver document files never approved, waiting for (or past) deletion from Storage. Admins can see failures.';
create index driver_document_file_cleanup_due
  on public.driver_document_file_cleanup (queued_at) where deleted_at is null;
alter table public.driver_document_file_cleanup enable row level security;
revoke all on public.driver_document_file_cleanup from public, anon, authenticated;
grant select on public.driver_document_file_cleanup to authenticated;
create policy driver_document_file_cleanup_admin_read
  on public.driver_document_file_cleanup for select to authenticated
  using (public.is_admin((select auth.uid())));

create function public.remember_approved_driver_document()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'approved' then
    insert into public.driver_document_approved_files (storage_path, driver_id)
    values (new.storage_path, new.driver_id)
    on conflict do nothing;
  end if;
  return null;
end;
$$;
revoke all on function public.remember_approved_driver_document() from public, anon, authenticated;
create trigger driver_document_remember_approved
  after insert or update of status, storage_path on public.driver_documents
  for each row execute function public.remember_approved_driver_document();

create function public.queue_replaced_driver_document()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- The file now in use must never be deleted, even if it was queued once.
  delete from public.driver_document_file_cleanup
   where storage_path = new.storage_path and deleted_at is null;
  if old.storage_path is not null
     and old.storage_path is distinct from new.storage_path
     and not exists (select 1 from public.driver_document_approved_files a
                      where a.storage_path = old.storage_path) then
    insert into public.driver_document_file_cleanup
      (driver_id, document_type, storage_path, replaced_by)
    values (old.driver_id, old.document_type, old.storage_path,
            coalesce((select auth.uid()), new.driver_id))
    on conflict (storage_path) do nothing;
  end if;
  return null;
end;
$$;
revoke all on function public.queue_replaced_driver_document() from public, anon, authenticated;
create trigger driver_document_queue_replaced
  after update of storage_path on public.driver_documents
  for each row execute function public.queue_replaced_driver_document();

-- Hands out files due for deletion: never one in use or ever approved, and a
-- failed one only after a back-off (1, 2, 4 ... minutes, up to a day).
create function public.claim_document_file_cleanup(p_limit integer default 50)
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
       and not exists (select 1 from public.driver_document_approved_files a
                        where a.storage_path = c.storage_path)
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
revoke all on function public.claim_document_file_cleanup(integer) from public, anon, authenticated;
grant execute on function public.claim_document_file_cleanup(integer) to service_role;

-- Records the outcome. A deletion goes in the audit log once; an error is
-- kept (shortened) for admins and the row is tried again later.
create function public.finish_document_file_cleanup(p_id uuid, p_error text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v public.driver_document_file_cleanup%rowtype;
begin
  select * into v from public.driver_document_file_cleanup where id = p_id for update;
  if not found or v.deleted_at is not null then
    return;
  end if;
  if p_error is not null then
    update public.driver_document_file_cleanup
       set last_error = left(p_error, 200) where id = p_id;
    return;
  end if;
  update public.driver_document_file_cleanup
     set deleted_at = now(), last_error = null where id = p_id;
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (coalesce(v.replaced_by, v.driver_id), 'driver_document.replaced_file_deleted',
          v.driver_id,
          jsonb_build_object('document_type', v.document_type, 'cleanup_id', v.id));
end;
$$;
revoke all on function public.finish_document_file_cleanup(uuid, text) from public, anon, authenticated;
grant execute on function public.finish_document_file_cleanup(uuid, text) to service_role;
