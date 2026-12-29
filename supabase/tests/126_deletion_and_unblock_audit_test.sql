-- pgTAP: an account deletion leaves one nameless audit line; an unblock
-- leaves one line of who unblocked whom (20261229110000).
begin;
select plan(12);

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000126' || s)::uuid, 'dl-' || s || '@example.test',
       jsonb_build_object('display_name', 'Zed Unique' || s, 'mobile_number', '+6391700126' || n)
  from (values ('a1', '01'), ('a2', '02'), ('a3', '03'), ('a4', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = 'commuter'
 where id::text like '%-0000000126__';
insert into public.personal_blocks (blocker_id, blocked_id, blocked_name)
values ('00000000-0000-0000-0000-0000000126a1', '00000000-0000-0000-0000-0000000126a2', 'Zed Uniquea2'),
       ('00000000-0000-0000-0000-0000000126a3', '00000000-0000-0000-0000-0000000126a4', 'Zed Uniquea4');

create function pg_temp.lines(p text) returns integer language sql as $$
  select count(*)::integer from public.admin_audit_logs where action = p $$;

-- Unblock
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000126a1', true);
delete from public.personal_blocks where blocked_id = '00000000-0000-0000-0000-0000000126a2';
delete from public.personal_blocks where blocked_id = '00000000-0000-0000-0000-0000000126a2';
select is((select count(*)::integer from public.admin_audit_logs), 0,
          'SECURITY: a commuter cannot read the audit log');
reset role;
select is(pg_temp.lines('block.removed'), 1, 'one line for an unblock, none for repeating it');
select is((select actor_id::text || ' ' || target_profile_id::text from public.admin_audit_logs
            where action = 'block.removed'),
          '00000000-0000-0000-0000-0000000126a1 00000000-0000-0000-0000-0000000126a2',
          'who unblocked whom');
select ok((select created_at is not null from public.admin_audit_logs where action = 'block.removed'),
          'and when');

-- Account deletion
set local role service_role;
select lives_ok($$select public.delete_account('00000000-0000-0000-0000-0000000126a3')$$,
                'an account with a block is deleted');
select throws_ok($$select public.delete_account('00000000-0000-0000-0000-0000000126a3')$$,
                 null, null, 'deleting it again is refused');
select throws_ok($$select public.delete_account('00000000-0000-0000-0000-0000000126ff')$$,
                 null, null, 'an unknown account is refused');
reset role;
select is(pg_temp.lines('account.deleted'), 1, 'one line per deletion, none for refused tries');
select is((select coalesce(actor_id::text, '') || coalesce(target_profile_id::text, '') || metadata::text
             from public.admin_audit_logs where action = 'account.deleted'),
          '{}', 'with no actor, no target and no details');
select is((select count(*)::integer from public.admin_audit_logs
            where (actor_id::text || target_profile_id::text || metadata::text || coalesce(reason, ''))
                  ~ '0000000126a3|Uniquea3|dl-a3|170012603'), 0,
          'nothing in the log points to the deleted person');
select is(pg_temp.lines('block.removed'), 1, 'the deleted account''s own block is not logged as an unblock');
select ok((select created_at is not null from public.admin_audit_logs where action = 'account.deleted'),
          'the deletion line keeps its time');

select * from finish();
rollback;
