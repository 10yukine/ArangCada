-- Readiness plan L1 and L2, before retention is ever switched on.
-- L1: a document file deleted by retention was logged as if the driver had
--     deleted it, with no document type. It now has no person, its own action
--     (driver_document.retention_file_deleted) and the document type.
-- L2: run_retention deleted records without a line. Each run that changes
--     anything now leaves one line (retention.run) with the kind, the count
--     and the period, and no names.
-- Also: the audit page filed retention.setting_changed under Accounts with no
-- detail. Retention lines now sit under Settings, name the kind of record,
-- and system actions read "The system".

-- Approved files remember their document type, so a file deleted years after
-- it was replaced can still be named. Files of documents still on record get
-- it now; a file already replaced before this has none (logged without it).
alter table public.driver_document_approved_files
  add column document_type public.document_type;
update public.driver_document_approved_files f set document_type = d.document_type
  from public.driver_documents d
 where d.storage_path = f.storage_path and d.driver_id = f.driver_id;
create or replace function public.remember_approved_driver_document()
returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if new.status = 'approved' then
    insert into public.driver_document_approved_files (storage_path, driver_id, document_type)
    values (new.storage_path, new.driver_id, new.document_type)
    on conflict do nothing;
  end if;
  return null;
end;
$f$;

do $$
declare
  v_func constant regprocedure := 'public.finish_document_file_cleanup(uuid,text)'::regprocedure;
  v_definition text := pg_get_functiondef(v_func);
  v_old constant text := '  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (coalesce(v.replaced_by, v.driver_id), ''driver_document.replaced_file_deleted'',';
  v_new constant text := '  if v.reason = ''retention'' then
    insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
    values (null, ''driver_document.retention_file_deleted'', v.driver_id,
            jsonb_build_object(''document_type'', v.document_type,
                               ''cleanup_id'', v.id));
    return;
  end if;
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (coalesce(v.replaced_by, v.driver_id), ''driver_document.replaced_file_deleted'',';
begin
  if (length(v_definition) - length(replace(v_definition, v_old, ''))) <> length(v_old) then
    raise exception 'finish_document_file_cleanup changed; review the retention audit migration';
  end if;
  execute replace(v_definition, v_old, v_new);
end;
$$;

do $$
declare
  v_func constant regprocedure := 'public.run_retention(text,integer)'::regprocedure;
  v_definition text := pg_get_functiondef(v_func);
  v_queue_old constant text := '      insert into public.driver_document_file_cleanup (driver_id, storage_path, reason)
      select f.driver_id, f.storage_path, ''retention''
        from public.driver_document_approved_files f';
  v_queue_new constant text := '      insert into public.driver_document_file_cleanup
             (driver_id, storage_path, reason, document_type)
      select f.driver_id, f.storage_path, ''retention'', f.document_type
        from public.driver_document_approved_files f';
  v_end_old constant text := '  end case;
  return v_count;';
  v_end_new constant text := '  end case;
  if v_count > 0 then
    insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
    values (null, ''retention.run'', null, jsonb_build_object(
      ''kind'', p_key, ''count'', v_count,
      ''period'', (select period::text from public.retention_settings where key = p_key)));
  end if;
  return v_count;';
  v_part text;
begin
  foreach v_part in array array[v_queue_old, v_end_old] loop
    if (length(v_definition) - length(replace(v_definition, v_part, ''))) <> length(v_part) then
      raise exception 'run_retention changed; review the retention audit migration';
    end if;
  end loop;
  execute replace(replace(v_definition, v_queue_old, v_queue_new), v_end_old, v_end_new);
end;
$$;

do $$
declare
  v_func constant regprocedure := 'public.audit_log(text,text,timestamptz,uuid,integer)'::regprocedure;
  v_definition text := pg_get_functiondef(v_func);
  v_kind_old constant text := 'when l.action like any (array[''account_rules.%'', ''evaluation.%'']) then ''settings''';
  v_kind_new constant text := 'when l.action like any (array[''account_rules.%'', ''evaluation.%'', ''retention.%'']) then ''settings''';
  v_detail_old constant text := 'l.metadata ->> ''document_type'', l.metadata ->> ''kind'') as detail';
  v_detail_new constant text := 'l.metadata ->> ''document_type'', l.metadata ->> ''kind'', l.metadata ->> ''key'') as detail';
  v_system_old constant text := 'x.action in (''ride.expired'', ''ride.no_driver_available'', ''profile.unsuspend'')';
  v_system_new constant text := 'x.action in (''ride.expired'', ''ride.no_driver_available'', ''profile.unsuspend'',
                               ''retention.run'', ''driver_document.retention_file_deleted'')';
  v_part text;
begin
  foreach v_part in array array[v_kind_old, v_detail_old, v_system_old] loop
    if (length(v_definition) - length(replace(v_definition, v_part, ''))) <> length(v_part) then
      raise exception 'audit_log changed; review the retention audit migration';
    end if;
  end loop;
  execute replace(replace(replace(v_definition, v_kind_old, v_kind_new),
                          v_detail_old, v_detail_new), v_system_old, v_system_new);
end;
$$;
