-- Joshua, Dec 29 ("Log both"):
-- 1. Deleting an account leaves one audit line that an account was deleted,
--    with its time and nothing that points to the person: no actor, no
--    target, no metadata.
-- 2. Unblocking someone leaves a line saying who unblocked whom, and when.
--    Blocking itself is still recorded only in personal_blocks.

do $$
declare
  v_func constant regprocedure := 'public.delete_account(uuid)'::regprocedure;
  v_anchor constant text := 'delete from auth.users where id = p_user_id;';
  v_definition text := pg_get_functiondef(v_func);
begin
  if (length(v_definition) - length(replace(v_definition, v_anchor, '')))
     <> length(v_anchor) then
    raise exception 'delete_account changed; review the deletion audit migration';
  end if;
  execute replace(v_definition, v_anchor, v_anchor || '
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (null, ''account.deleted'', null, ''{}''::jsonb);');
end;
$$;

create function public.log_unblock()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- An account being deleted takes its blocks with it; that is not an unblock.
  if exists (select 1 from public.profiles where id = old.blocker_id)
     and exists (select 1 from public.profiles where id = old.blocked_id) then
    insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
    values (old.blocker_id, 'block.removed', old.blocked_id, '{}'::jsonb);
  end if;
  return null;
end;
$$;
revoke all on function public.log_unblock() from public, anon, authenticated;
create trigger personal_blocks_log_unblock
  after delete on public.personal_blocks
  for each row execute function public.log_unblock();
