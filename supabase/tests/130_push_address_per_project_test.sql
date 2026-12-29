-- pgTAP: pushes go to this project's own dispatch_fcm address, or nowhere
-- (readiness plan B5, 20261229150000).
begin;
select plan(13);

create table pg_temp.posts (url text, body jsonb);
create or replace function net.http_post(url text, body jsonb default '{}'::jsonb,
  params jsonb default '{}'::jsonb, headers jsonb default '{}'::jsonb,
  timeout_milliseconds integer default 5000)
returns bigint language plpgsql as $$
begin
  if body ->> 'fail' is not null or url like '%fail%' then raise exception 'network down'; end if;
  insert into pg_temp.posts values (url, body);
  return 1;
end;
$$;
create function pg_temp.mode(text) returns void language plpgsql as $f$
begin
  execute 'create or replace function public.push_transport() returns text '
       || 'language sql stable security definer set search_path = '''' as '
       || quote_literal('select ' || quote_literal($1) || '::text');
end;
$f$;

insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000130' || s)::uuid, 'pa-' || s || '@example.test',
       jsonb_build_object('display_name', 'PA ' || s, 'mobile_number', '+6391700130' || n)
  from (values ('a1', '01'), ('b1', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000130__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000130b1', (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000130c1', 'approved');
insert into public.driver_documents (driver_id, document_type, storage_path, status, expires_on)
select '00000000-0000-0000-0000-0000000130b1', t, '00000000-0000-0000-0000-0000000130b1/x', 'approved',
       public.today_in_manila() + 5
  from unnest(public.driver_required_document_types()) t;
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff, idempotency_key)
select '00000000-0000-0000-0000-0000000130a1', '00000000-0000-0000-0000-0000000130b1', z.id,
       'driver_assigned', 'special', z.terminal_point, z.terminal_point, 'pa-t1'
  from public.toda_zones z where z.code = 'CAL-POB-01';
create function pg_temp.notices() returns integer language sql as $$
  select count(*)::integer from public.document_expiry_notices
   where driver_id = '00000000-0000-0000-0000-0000000130b1' $$;

-- No address set (a new staging copy).
select is(public.push_dispatch_url(), null, 'no address is set here');
select pg_temp.mode('unset');
select lives_ok($$update public.trips set status = 'accepted' where idempotency_key = 'pa-t1'$$,
                'unset: a trip update still works');
select is((select count(*)::integer from pg_temp.posts), 0, 'unset: no push is sent');
select is(public.send_document_expiry_notices(), 0, 'unset: no expiry notice is sent');
select is(pg_temp.notices(), 0, 'unset: and none is marked as sent');
select isnt(public.push_setup_problem(), null, 'unset with a push secret: the setup problem is named');

-- The project's own address.
insert into vault.decrypted_secrets (name, decrypted_secret)
values ('fcm_dispatch_url', 'https://staging-ref.supabase.co/functions/v1/dispatch_fcm');
select is(public.push_dispatch_url(), 'https://staging-ref.supabase.co/functions/v1/dispatch_fcm',
          'the address comes from this project''s Vault');
select pg_temp.mode('ready');
select is(public.push_setup_problem(), null, 'ready: no setup problem');
update public.trips set status = 'driver_en_route' where idempotency_key = 'pa-t1';
select is((select array_agg(distinct url) from pg_temp.posts),
          array['https://staging-ref.supabase.co/functions/v1/dispatch_fcm'],
          'ready: the trip push goes to this project only');
select ok(public.send_document_expiry_notices() > 0 and pg_temp.notices() > 0,
          'ready: expiry notices are sent and recorded');
select is((select count(*)::integer from pg_temp.posts where url not like 'https://staging-ref.%'), 0,
          'nothing went to any other project');

-- A failing push never fails the trip change.
update vault.decrypted_secrets set decrypted_secret = 'https://fail-ref.supabase.co/functions/v1/dispatch_fcm'
 where name = 'fcm_dispatch_url';
select lives_ok($$update public.trips set status = 'arrived' where idempotency_key = 'pa-t1'$$,
                'a push that fails leaves the trip update in place');
update vault.decrypted_secrets set decrypted_secret = 'https://evil.example/collect'
 where name = 'fcm_dispatch_url';
select is(public.push_dispatch_url(), null, 'an address that isn''t a dispatch_fcm address is ignored');

select * from finish();
rollback;
