#!/usr/bin/env bash
# Migration and rollback rehearsal on plain local Postgres, synthetic rows only.
#   bash scripts/rehearse_migrations.sh <main checkout> [base commit]
# 1. Builds main's schema (from the given checkout) in arangcada_rehearsal and
#    adds synthetic rows.  2. Dumps it.  3. Applies each migration file this
#    branch has and main lacks, one at a time, timing each and listing the
#    tables it locked in a mode that blocks writes, read before each commit,
#    and running the 4063 contract after every file.  4. Runs this branch's contract test and
#    the 4063 contract against it.  5. Restores the dump, timed, and checks
#    that every table's rows match the dump and that 4063's contract passes.
# Never point this at a hosted database.
set -euo pipefail
MAIN="$1"; ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DB=arangcada_rehearsal; DUMP=/tmp/rehearsal_main.dump
P=(psql -v ON_ERROR_STOP=1 -qAt)

bash "$MAIN/scripts/run_db_tests.sh" "$DB" >/dev/null
"${P[@]}" -d "$DB" -f "$ROOT/scripts/rehearsal_seed.sql"
counts() {
  "${P[@]}" -d "$1" -c "select string_agg(t || '=' || n, ' ' order by t) from (
    select c.relname t, (xpath('/row/n/text()', query_to_xml(
      format('select count(*) n from public.%I', c.relname), false, true, '')))[1]::text n
      from pg_class c join pg_namespace s on s.oid = c.relnamespace
     where s.nspname = 'public' and c.relkind = 'r') x"
}
checksum() {
  "${P[@]}" -d "$1" -c "select md5(string_agg(md5(t), '' order by t)) from (
    select relname || ':' || (xpath('/row/h/text()', query_to_xml(format(
      'select md5(coalesce(string_agg(r::text, ''|'' order by r::text), '''')) h from public.%I r',
      relname), false, true, '')))[1]::text t
      from pg_class c join pg_namespace s on s.oid = c.relnamespace
     where s.nspname = 'public' and c.relkind = 'r') x"
}
BEFORE_COUNTS=$(counts "$DB"); BEFORE_SUM=$(checksum "$DB")
pg_dump -Fc -d "$DB" -f "$DUMP"
echo "dump: $(du -h "$DUMP" | cut -f1)"

# Hosted Supabase has auth.sessions; main's local shim predates it.
"${P[@]}" -d "$DB" -c "create table if not exists auth.sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz default now(), user_agent text)"
applied=$(ls "$MAIN"/supabase/migrations | sort)
# Locks are read inside each transaction, just before it commits: a file's
# own "commit;" lines get the lock query in front of them. Modes listed are
# the ones that block writes to the table (or reads, for AccessExclusive).
LOCKQ="select 'LOCKS ' || coalesce(string_agg(distinct c.relname || ':' || replace(l.mode, 'Lock', ''), ','), '-')
  from pg_locks l join pg_class c on c.oid = l.relation join pg_namespace n on n.oid = c.relnamespace
 where l.pid = pg_backend_pid() and c.relkind = 'r' and n.nspname in ('public', 'storage', 'auth')
   and l.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock');"
n=0
for f in $(ls "$ROOT"/supabase/migrations | sort); do
  if grep -qx "$f" <<<"$applied"; then continue; fi
  n=$((n + 1))
  start=$(date +%s%N)
  out=$(mktemp)
  if ! { echo "begin;"; awk -v q="$LOCKQ" 'tolower($0) ~ /^commit;[[:space:]]*$/ { print q } { print }' \
           "$ROOT/supabase/migrations/$f"; echo ";"; echo "$LOCKQ"; echo "commit;"; } \
       | "${P[@]}" -d "$DB" >"$out" 2>&1; then
    echo "migrate $f FAILED:"; tail -3 "$out"; exit 1
  fi
  locks=$(grep '^LOCKS ' "$out" | sed 's/^LOCKS //' | tr '\n' ',' | tr ',' '\n' | grep -v '^-$' | grep -v '^$' | sort -u | paste -sd, - || true)
  ms=$(( ($(date +%s%N) - start) / 1000000 ))
  # 4063 must keep working after every file, so the update can stop anywhere.
  c4063=$("${P[@]}" -d "$DB" -f /tmp/c_d6128ac.sql | grep -c '^not ok' || true)
  echo "migrate $n $f $ms ms, 4063 contract failures: $c4063, write-blocking locks: ${locks:--}"
done
for t in "$ROOT/supabase/tests/123_app_contract_test.sql" /tmp/c_d6128ac.sql /tmp/c_aded618.sql; do
  echo "contract $(basename "$t") on migrated: $("${P[@]}" -d "$DB" -f "$t" | grep -c '^not ok' || true) failures"
done
AFTER_COUNTS=$(counts "$DB")
start=$(date +%s%N)
psql -qAt -d postgres -c "drop database $DB" -c "create database $DB"
pg_restore -d "$DB" "$DUMP" 2>/dev/null || true
echo "restore $(( ($(date +%s%N) - start) / 1000000 )) ms"
[ "$(counts "$DB")" = "$BEFORE_COUNTS" ] && echo "rows after restore: same counts" || echo "rows after restore: COUNTS DIFFER"
[ "$(checksum "$DB")" = "$BEFORE_SUM" ] && echo "rows after restore: same content" || echo "rows after restore: CONTENT DIFFERS"
echo "contract 4063 after restore: $("${P[@]}" -d "$DB" -f /tmp/c_d6128ac.sql | grep -c '^not ok' || true) failures"
echo "row counts before:   $BEFORE_COUNTS" | cut -c1-400
echo "row counts migrated: $AFTER_COUNTS" | cut -c1-400
