#!/usr/bin/env bash
# Readiness matrix R3 and R4 with two real connections, synthetic rows only.
#   bash scripts/sos_two_connection_check.sh [template db, default arangcada_test]
# R3: the same SOS key sent twice at the same moment gives one report, and
#     both callers get it back. R4: two different keys after the trip from
#     the same person give one report and one refusal (22023).
# Never point this at a hosted database.
set -uo pipefail
TPL="${1:-arangcada_test}"; DB=arangcada_two_conn; W=$(mktemp -d)
psql -qAt -d postgres -c "drop database if exists $DB" -c "create database $DB template $TPL" >/dev/null
psql -qAt -v ON_ERROR_STOP=1 -d "$DB" >/dev/null <<'SQL'
insert into auth.users (id, email, raw_user_meta_data)
select ('00000000-0000-0000-0000-0000000998' || s)::uuid, 'tc-' || s || '@example.test',
       jsonb_build_object('display_name', 'TC ' || s, 'mobile_number', '+6391700998' || n)
  from (values ('a1', '01'), ('b1', '03'), ('c1', '04')) v(s, n);
update public.profiles set phone_verified_at = now(), role = case left(right(id::text, 2), 1)
  when 'a' then 'commuter' when 'b' then 'driver' else 'admin' end::public.user_role
 where id::text like '%-0000000998__';
insert into public.driver_profiles (id, toda_zone_id, promoted_by, verification_status)
values ('00000000-0000-0000-0000-0000000998b1', (select id from public.toda_zones where code = 'CAL-POB-01'),
        '00000000-0000-0000-0000-0000000998c1', 'approved');
insert into public.trips (rider_id, driver_id, toda_zone_id, status, ride_type, pickup, dropoff, idempotency_key)
select '00000000-0000-0000-0000-0000000998a1', '00000000-0000-0000-0000-0000000998b1', z.id,
       'in_progress', 'special', z.terminal_point, z.terminal_point, 'tc-t1'
  from public.toda_zones z where z.code = 'CAL-POB-01';
SQL
send() { # key, seconds to hold the transaction open
  psql -qAt -d "$DB" -v key="$1" -v hold="$2" 2>&1 <<'SQL'
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000998a1', true) \g /dev/null
select 'got ' || id from public.create_sos_report(
  (select id from public.trips where idempotency_key = 'tc-t1'), 'Unsafe', null, null, null, :'key');
select pg_sleep(:hold) \g /dev/null
commit;
SQL
}
pair() { send "$1" 3 >"$W/a" & sleep 1; send "$2" 0 >"$W/b"; wait
  echo "  first:  $(grep -Eo 'got .*|ERROR: .*' "$W/a" | head -1)"
  echo "  second: $(grep -Eo 'got .*|ERROR: .*' "$W/b" | head -1)"; }
echo "R3 same key at once, during the trip:"; pair tc-same tc-same
psql -qAt -d "$DB" -c "update public.trips set status = 'completed' where idempotency_key = 'tc-t1'" >/dev/null
echo "R4 two keys at once, after the trip:"; pair tc-k1 tc-k2
echo "reports: $(psql -qAt -d "$DB" -c "select string_agg(idempotency_key || ':' || after_trip, ' ' order by created_at)
  from public.sos_reports where trip_id = (select id from public.trips where idempotency_key = 'tc-t1')")"
psql -qAt -d postgres -c "drop database $DB" >/dev/null; rm -rf "$W"
