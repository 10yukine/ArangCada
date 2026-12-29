-- Joshua, Dec 29 ("Log blocks too"): a block leaves an audit line of who
-- blocked whom, and when, to match the unblock line. A trigger covers every
-- way a block is made; a repeated block (on conflict do nothing) adds no row
-- and so no line. Blocks made before this have no line; none are backfilled.
create function public.log_block()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values (new.blocker_id, 'block.added', new.blocked_id, '{}'::jsonb);
  return null;
end;
$$;
revoke all on function public.log_block() from public, anon, authenticated;
create trigger personal_blocks_log_block
  after insert on public.personal_blocks
  for each row execute function public.log_block();
