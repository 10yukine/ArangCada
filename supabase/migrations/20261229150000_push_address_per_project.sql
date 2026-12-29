-- Readiness plan B5. trips_fcm_webhook and send_document_expiry_notices had
-- the live project's dispatch_fcm address written into them, so a hosted
-- staging copy would post whole trip rows to the live project.
--
-- The address now comes from this project's own Vault secret
-- fcm_dispatch_url. Each project sets it once:
--   select vault.create_secret('https://<project-ref>.supabase.co/functions/v1/dispatch_fcm',
--                              'fcm_dispatch_url');
-- * Not set (a new staging copy): no push is sent, no expiry notice is
--   marked as sent, and a trip update never fails because of it.
-- * Set: as before.
-- * pg_net missing (local tests): as before, nothing is posted.
-- The migration stops where pg_net and the push secret exist but the address
-- doesn't, so the live project can't quietly stop sending pushes. On live,
-- set fcm_dispatch_url before applying this file (runbook step).

create function public.push_dispatch_url()
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  v_url text;
begin
  select nullif(trim(decrypted_secret), '') into v_url
    from vault.decrypted_secrets where name = 'fcm_dispatch_url' limit 1;
  if v_url is null or v_url !~ '^https://[^/]+/functions/v1/dispatch_fcm$' then
    return null;
  end if;
  return v_url;
end;
$$;
revoke all on function public.push_dispatch_url() from public, anon, authenticated;

-- 'none': no pg_net here (local); 'unset': pg_net but no address (do nothing);
-- 'ready': send.
create function public.push_transport()
returns text language sql stable security definer set search_path = '' as $$
  select case
    when not exists (select 1 from pg_catalog.pg_extension where extname = 'pg_net') then 'none'
    when public.push_dispatch_url() is null then 'unset'
    else 'ready' end
$$;
revoke all on function public.push_transport() from public, anon, authenticated;

-- A message when this project would lose pushes, else null. Used by the
-- guard below and by the live preflight.
create function public.push_setup_problem()
returns text language sql stable security definer set search_path = '' as $$
  select case
    when public.push_transport() = 'unset'
         and exists (select 1 from vault.decrypted_secrets where name = 'fcm_webhook_secret')
    then 'fcm_dispatch_url is not set in this project''s Vault, but fcm_webhook_secret is: pushes would stop. Set fcm_dispatch_url to this project''s dispatch_fcm address first.'
  end
$$;
revoke all on function public.push_setup_problem() from public, anon, authenticated;

do $$
begin
  if public.push_setup_problem() is not null then
    raise exception '%', public.push_setup_problem();
  end if;
end;
$$;

create or replace function public.trips_fcm_webhook()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  webhook_secret text;
begin
  if tg_op = 'UPDATE' and old.status = new.status then
    return new;
  end if;
  if new.status not in ('driver_assigned', 'accepted', 'driver_en_route', 'arrived',
                        'completed', 'cancelled_by_rider', 'cancelled_by_driver',
                        'no_driver_available')
     or public.push_transport() <> 'ready' then
    return new;
  end if;
  select decrypted_secret into webhook_secret
    from vault.decrypted_secrets where name = 'fcm_webhook_secret' limit 1;
  begin
    -- A push failing must never undo the trip change itself.
    execute 'select net.http_post($1, body := $2, headers := $3)'
      using public.push_dispatch_url(),
            jsonb_build_object(
              'type', tg_op, 'table', tg_relname, 'schema', tg_table_schema,
              'record', row_to_json(new),
              'old_record', case when tg_op = 'UPDATE' then row_to_json(old) else null end),
            jsonb_build_object('Content-Type', 'application/json',
                               'x-webhook-secret', coalesce(webhook_secret, ''));
  exception when others then
    raise warning 'trips_fcm_webhook: push not queued (%)', sqlstate;
  end;
  return new;
end;
$$;

do $$
declare
  v_func constant regprocedure := 'public.send_document_expiry_notices()'::regprocedure;
  v_definition text := pg_get_functiondef(v_func);
  v_net_old constant text := 'v_net constant boolean := exists (select 1 from pg_catalog.pg_extension where extname = ''pg_net'');';
  v_net_new constant text := 'v_mode constant text := public.push_transport();
  v_net constant boolean := v_mode = ''ready'';';
  v_gate_old constant text := '  if v_net then
    select decrypted_secret into v_secret';
  v_gate_new constant text := '  if v_mode = ''unset'' then
    -- No address in this project: send nothing and mark nothing as sent.
    return 0;
  end if;
  if v_net then
    select decrypted_secret into v_secret';
  v_url_old constant text := '''https://zzcqyhtizvkuhrpfneth.supabase.co/functions/v1/dispatch_fcm''';
  v_url_new constant text := 'public.push_dispatch_url()';
  v_part text;
begin
  foreach v_part in array array[v_net_old, v_gate_old, v_url_old] loop
    if (length(v_definition) - length(replace(v_definition, v_part, ''))) <> length(v_part) then
      raise exception 'send_document_expiry_notices changed; review the push address migration';
    end if;
  end loop;
  v_definition := replace(v_definition, v_net_old, v_net_new);
  v_definition := replace(v_definition, v_gate_old, v_gate_new);
  v_definition := replace(v_definition, v_url_old, v_url_new);
  execute v_definition;
end;
$$;
