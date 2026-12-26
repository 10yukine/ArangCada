-- Account rules the evaluators asked for (26 Dec 2026): suspensions that end by
-- themselves, short booking pauses for reported commuters, disputes, and
-- personal blocks. All of it is decided here; the apps only show it.

-- ---------------------------------------------------------------------------
-- Settings, so the LGU can change a number without a release.
-- ---------------------------------------------------------------------------
create table public.account_rule_settings (
  id boolean primary key default true check (id),
  -- Hours a commuter's booking pauses for each kind of driver report. 0 means
  -- the report goes to an administrator and pauses nothing.
  pause_hours jsonb not null default jsonb_build_object(
    'unpaid_fare', 6, 'damaged_vehicle_non_emergency', 6, 'passenger_late', 0,
    'rude_unprofessional', 0, 'disputed_fare', 0, 'other', 0),
  -- One driver can pause the same commuter once in this many days.
  same_driver_days integer not null default 30 check (same_driver_days between 1 and 365),
  -- A report counts only if it is filed this soon after the trip.
  report_within_hours integer not null default 48 check (report_within_hours between 1 and 720),
  -- This many standing strikes in the window asks an administrator to decide.
  strikes_to_review integer not null default 3 check (strikes_to_review between 1 and 20),
  strike_window_days integer not null default 90 check (strike_window_days between 1 and 730),
  updated_by uuid references public.profiles (id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.account_rule_settings default values;
alter table public.account_rule_settings enable row level security;
revoke all on public.account_rule_settings from public, anon, authenticated;
grant select on public.account_rule_settings to authenticated;
create policy account_rule_settings_admin_read on public.account_rule_settings
  for select to authenticated using (public.is_admin((select auth.uid())));

create function public.set_account_rules(
  p_unpaid_fare_hours integer, p_damage_hours integer, p_strikes_to_review integer)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin((select auth.uid())) then
    raise exception 'Only an LGU administrator can change these rules.' using errcode = '42501';
  end if;
  if p_unpaid_fare_hours not between 0 and 72 or p_damage_hours not between 0 and 72 then
    raise exception 'An automatic pause can last up to 72 hours. Suspend the account for longer.'
      using errcode = '22023';
  end if;
  update public.account_rule_settings
     set pause_hours = pause_hours || jsonb_build_object(
           'unpaid_fare', p_unpaid_fare_hours, 'damaged_vehicle_non_emergency', p_damage_hours),
         strikes_to_review = p_strikes_to_review,
         updated_by = (select auth.uid()), updated_at = now()
   where id;
  insert into public.admin_audit_logs (actor_id, action, metadata)
  values ((select auth.uid()), 'account_rules.updated', jsonb_build_object(
    'unpaid_fare_hours', p_unpaid_fare_hours, 'damage_hours', p_damage_hours,
    'strikes_to_review', p_strikes_to_review));
end;
$$;
revoke all on function public.set_account_rules(integer, integer, integer) from public, anon;
grant execute on function public.set_account_rules(integer, integer, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- Suspensions with an end date
-- ---------------------------------------------------------------------------
alter table public.profiles add column suspended_until timestamptz;
comment on column public.profiles.suspended_until is
  'When a suspension ends by itself. Null while suspended means until an administrator lifts it.';

create function public.clear_suspension_end()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status <> 'suspended' then
    new.suspended_until := null;
  end if;
  return new;
end;
$$;
revoke all on function public.clear_suspension_end() from public, anon, authenticated;
create trigger profiles_z_clear_suspension_end
  before update of status on public.profiles
  for each row execute function public.clear_suspension_end();

create function public.admin_suspend_profile(
  p_profile_id uuid, p_until timestamptz, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_until is not null and p_until <= now() then
    raise exception 'Choose an end date in the future.' using errcode = '22023';
  end if;
  if p_until > now() + interval '2 years' then
    raise exception 'Choose an end date within two years, or leave it open.' using errcode = '22023';
  end if;
  -- Checks the administrator and the reason, and closes the open trips.
  perform public.admin_set_profile_status(p_profile_id, 'suspended', p_reason);
  update public.profiles set suspended_until = p_until where id = p_profile_id;
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values ((select auth.uid()), 'profile.suspension_end_set', p_profile_id,
          jsonb_build_object('until', p_until));
end;
$$;
revoke all on function public.admin_suspend_profile(uuid, timestamptz, text) from public, anon;
grant execute on function public.admin_suspend_profile(uuid, timestamptz, text) to authenticated;

-- Run every five minutes. Also takes a driver offline when a document expires
-- while they are online; dispatch already refuses them either way.
create function public.apply_account_schedule()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_count integer;
begin
  with ended as (
    update public.profiles set status = 'active', updated_at = now()
     where status = 'suspended' and suspended_until <= now()
    returning id
  )
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, reason)
  select null, 'profile.unsuspend', id, 'The suspension reached its end date.' from ended;
  get diagnostics v_count = row_count;

  update public.driver_availability a set is_online = false, updated_at = now()
   where a.is_online and not public.can_driver_go_online(a.driver_id);
  return v_count;
end;
$$;
revoke all on function public.apply_account_schedule() from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.unschedule('apply-account-schedule')
      where exists (select 1 from cron.job where jobname = 'apply-account-schedule');
    perform cron.schedule('apply-account-schedule', '*/5 * * * *',
      $cron$select public.apply_account_schedule()$cron$);
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Strikes and booking pauses
-- ---------------------------------------------------------------------------
alter table public.complaints drop constraint complaints_category_known;
alter table public.complaints add constraint complaints_category_known check (category in (
  'driver_late', 'unsafe_driving_non_emergency', 'rude_unprofessional', 'wrong_route',
  'vehicle_condition', 'overcharged', 'passenger_late', 'damaged_vehicle_non_emergency',
  'disputed_fare', 'unpaid_fare', 'other'));

-- Kept beside the report, not on it: whoever filed a report can read their own
-- row, and the answer to it is for the administrator only.
create table public.complaint_answers (
  complaint_id uuid primary key references public.complaints (id) on delete cascade,
  statement text not null check (char_length(statement) between 1 and 1000),
  created_at timestamptz not null default now()
);
alter table public.complaint_answers enable row level security;
revoke all on public.complaint_answers from public, anon, authenticated;
grant select on public.complaint_answers to authenticated;
create policy complaint_answers_scoped_admin on public.complaint_answers
  for select to authenticated using (exists (
    select 1 from public.complaints c where c.id = complaint_id
      and public.has_admin_scope((select auth.uid()), c.toda_zone_id)));

create table public.commuter_strikes (
  id uuid primary key default gen_random_uuid(),
  rider_id uuid not null references public.profiles (id) on delete cascade,
  complaint_id uuid not null unique references public.complaints (id) on delete cascade,
  driver_id uuid references public.profiles (id) on delete set null,
  status text not null default 'standing' check (status in ('standing', 'lifted')),
  paused_until timestamptz not null,
  created_at timestamptz not null default now()
);
create index commuter_strikes_rider_idx on public.commuter_strikes (rider_id, created_at desc);
alter table public.commuter_strikes enable row level security;
revoke all on public.commuter_strikes from public, anon, authenticated;
grant select on public.commuter_strikes to authenticated;
create policy commuter_strikes_scoped_admin on public.commuter_strikes
  for select to authenticated using (exists (
    select 1 from public.complaints c where c.id = complaint_id
      and public.has_admin_scope((select auth.uid()), c.toda_zone_id)));

-- A driver's report of an unpaid fare or damage pauses the commuter's booking
-- for a few hours without waiting for an administrator. It is limited so it
-- cannot be used as a weapon: a finished trip the two shared, soon after it
-- ended, once per trip and once per driver and commuter in a month.
create function public.strike_for_complaint()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_rules public.account_rule_settings%rowtype;
  v_hours integer;
begin
  if new.complainant_role <> 'driver' then return new; end if;
  select * into v_rules from public.account_rule_settings where id;
  v_hours := coalesce((v_rules.pause_hours ->> new.category)::integer, 0);
  if v_hours <= 0 then return new; end if;

  perform 1 from public.trips t
   where t.id = new.trip_id and t.status = 'completed'
     and t.completed_at > now() - make_interval(hours => v_rules.report_within_hours);
  if not found then return new; end if;

  perform pg_advisory_xact_lock(hashtextextended(new.respondent_id::text, 0));
  if exists (select 1 from public.commuter_strikes s
              where s.rider_id = new.respondent_id and s.driver_id = new.complainant_id
                and s.created_at > now() - make_interval(days => v_rules.same_driver_days))
     or exists (select 1 from public.commuter_strikes s
                  join public.complaints c on c.id = s.complaint_id
                 where c.trip_id = new.trip_id) then
    return new;
  end if;

  insert into public.commuter_strikes (rider_id, complaint_id, driver_id, paused_until)
  values (new.respondent_id, new.id, new.complainant_id, now() + make_interval(hours => v_hours));
  return new;
end;
$$;
revoke all on function public.strike_for_complaint() from public, anon, authenticated;
create trigger complaints_strike after insert on public.complaints
  for each row execute function public.strike_for_complaint();

-- The administrator's decision on the report is the decision on the strike.
create function public.settle_strike()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.commuter_strikes
     set status = case when new.status = 'dismissed' then 'lifted' else 'standing' end
   where complaint_id = new.id;
  return new;
end;
$$;
revoke all on function public.settle_strike() from public, anon, authenticated;
create trigger complaints_settle_strike after update of status on public.complaints
  for each row when (new.status in ('resolved', 'dismissed'))
  execute function public.settle_strike();

create function public.booking_paused_until(p_rider_id uuid)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select max(paused_until) from public.commuter_strikes
   where rider_id = p_rider_id and status = 'standing' and paused_until > now()
$$;
revoke all on function public.booking_paused_until(uuid) from public, anon, authenticated;

create function public.refuse_paused_rider()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_until timestamptz := public.booking_paused_until(new.rider_id);
begin
  if v_until is not null then
    -- 22023: the app shows this sentence to the commuter as it is.
    raise exception 'Booking is paused on your account until %. Open Reports and blocks in Profile to see why or to dispute it.',
      to_char(v_until at time zone 'Asia/Manila', 'FMMon FMDD, FMHH12:MI AM')
      using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function public.refuse_paused_rider() from public, anon, authenticated;
create trigger trips_refuse_paused_rider before insert on public.trips
  for each row execute function public.refuse_paused_rider();

-- ---------------------------------------------------------------------------
-- Disputes: the other side of a report. The person reported learns the kind of
-- report and which trip, never the reporter's own words, and can answer once.
-- ---------------------------------------------------------------------------
create function public.reports_about_me()
returns table (id uuid, trip_at timestamptz, category text, status text,
               my_statement text, paused_until timestamptz)
language sql stable security definer set search_path = '' as $$
  select c.id, t.requested_at, c.category, c.status, a.statement,
         case when s.status = 'standing' and s.paused_until > now() then s.paused_until end
    from public.complaints c
    join public.trips t on t.id = c.trip_id
    left join public.commuter_strikes s on s.complaint_id = c.id
    left join public.complaint_answers a on a.complaint_id = c.id
   where c.respondent_id = (select auth.uid())
     and c.created_at > now() - interval '1 year'
   order by c.created_at desc limit 50
$$;
revoke all on function public.reports_about_me() from public, anon;
grant execute on function public.reports_about_me() to authenticated;

create function public.answer_report(p_complaint_id uuid, p_statement text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_complaint public.complaints%rowtype;
begin
  select * into v_complaint from public.complaints where id = p_complaint_id for update;
  if not found or v_complaint.respondent_id is distinct from (select auth.uid()) then
    raise exception 'That report is not about you.' using errcode = '42501';
  end if;
  if v_complaint.status in ('resolved', 'dismissed') then
    raise exception 'This report is already closed.' using errcode = '22023';
  end if;
  if exists (select 1 from public.complaint_answers a where a.complaint_id = p_complaint_id) then
    raise exception 'You have already answered this report.' using errcode = '22023';
  end if;
  if char_length(trim(coalesce(p_statement, ''))) not between 1 and 1000 then
    raise exception 'Write what happened, in up to 1,000 characters.' using errcode = '22023';
  end if;
  insert into public.complaint_answers (complaint_id, statement)
  values (p_complaint_id, trim(p_statement));
  -- Brings the report back to the console's attention through its live feed.
  update public.complaints set updated_at = now() where id = p_complaint_id;
  insert into public.admin_audit_logs (actor_id, action, target_profile_id, metadata)
  values ((select auth.uid()), 'complaint.disputed', (select auth.uid()),
          jsonb_build_object('complaint_id', p_complaint_id));
end;
$$;
revoke all on function public.answer_report(uuid, text) from public, anon;
grant execute on function public.answer_report(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Personal blocks: one person's choice, not a penalty. Nobody is told.
-- ---------------------------------------------------------------------------
create table public.personal_blocks (
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  -- Kept so the list can name the person after they change or delete an account.
  blocked_name text not null,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index personal_blocks_blocked_idx on public.personal_blocks (blocked_id);
alter table public.personal_blocks enable row level security;
revoke all on public.personal_blocks from public, anon, authenticated;
grant select (blocked_id, blocked_name, created_at), delete on public.personal_blocks to authenticated;
create policy personal_blocks_own_read on public.personal_blocks
  for select to authenticated using (blocker_id = (select auth.uid()));
create policy personal_blocks_own_delete on public.personal_blocks
  for delete to authenticated using (blocker_id = (select auth.uid()));

-- By trip, so nobody can test whether an account exists by blocking it.
create function public.block_trip_counterpart(p_trip_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid constant uuid := (select auth.uid());
  v_trip public.trips%rowtype;
  v_other uuid;
begin
  select * into v_trip from public.trips where id = p_trip_id;
  if not found or v_uid is null
     or (v_uid is distinct from v_trip.rider_id and v_uid is distinct from v_trip.driver_id) then
    raise exception 'You can block someone only from a trip you shared.' using errcode = '42501';
  end if;
  v_other := case when v_uid = v_trip.rider_id then v_trip.driver_id else v_trip.rider_id end;
  if v_other is null then
    raise exception 'There is nobody to block on this trip.' using errcode = '22023';
  end if;
  insert into public.personal_blocks (blocker_id, blocked_id, blocked_name)
  values (v_uid, v_other, coalesce(
    case when v_uid = v_trip.rider_id then v_trip.driver_display_name
         else v_trip.rider_display_name end, 'Someone'))
  on conflict do nothing;
end;
$$;
revoke all on function public.block_trip_counterpart(uuid) from public, anon;
grant execute on function public.block_trip_counterpart(uuid) to authenticated;

create function public.is_pair_blocked(p_a uuid, p_b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.personal_blocks
                  where (blocker_id = p_a and blocked_id = p_b)
                     or (blocker_id = p_b and blocked_id = p_a))
$$;
revoke all on function public.is_pair_blocked(uuid, uuid) from public, anon, authenticated;

-- Both searches for a driver. A trip already under way is not touched: the two
-- finish it and are not matched again.
do $$
declare
  v_func regprocedure;
  v_anchor constant text := 'and public.can_driver_go_online(driver.id)';
  v_definition text;
begin
  foreach v_func in array array[
    'public.request_ride(double precision,double precision,double precision,double precision,text,text,text,integer,boolean)'::regprocedure,
    'public.retry_dispatch(uuid)'::regprocedure
  ] loop
    v_definition := pg_get_functiondef(v_func);
    if (length(v_definition) - length(replace(v_definition, v_anchor, '')))
       <> length(v_anchor) then
      raise exception '% changed; review the account rules migration', v_func;
    end if;
    execute replace(v_definition, v_anchor,
      v_anchor || '
     and not public.is_pair_blocked(auth.uid(), driver.id)');
  end loop;
end;
$$;
