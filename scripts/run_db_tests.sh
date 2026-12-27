#!/usr/bin/env bash
#
# Rebuild a throwaway test database from scratch and run the pgTAP suite.
#
# Runs against a local PostgreSQL 16 + PostGIS + pgTAP install (WSL Ubuntu).
# No Docker and no Supabase CLI required.
#
# To run without a sudo password prompt, give your OS user a Postgres role
# once:
#
#   sudo -u postgres psql -c "create role $(whoami) superuser login;"
#
# Superuser is needed because the script creates databases and installs the
# postgis and pgtap extensions. This is a throwaway local test database; do
# not grant a role like this on a shared or hosted instance.
#
#   Usage:  bash scripts/run_db_tests.sh [--no-default-grants] [dbname]
#
# The database is dropped and recreated on every run, so the result is a clean
# reflection of supabase/migrations/ + supabase/seed.sql and nothing else.
#
# --no-default-grants builds the database without the "alter default
# privileges" block in 00_bootstrap_local.sql. Supabase stopped giving new
# tables and functions to anon, authenticated and service_role by default, so
# that block hides grants the migrations forgot. In this mode the script runs
# supabase/tests/grants/no_default_grants.sql and a scan of the app code
# instead of the pgTAP suite (the suite's own setup leans on the defaults).
# Run both modes: the default one because older projects, live included,
# still have those grants.

set -euo pipefail

NO_DEFAULT_GRANTS=0
if [ "${1:-}" = "--no-default-grants" ]; then
  NO_DEFAULT_GRANTS=1
  shift
fi
DB="${1:-arangcada_test}"
[ "$NO_DEFAULT_GRANTS" = 1 ] && [ -z "${1:-}" ] && DB=arangcada_nodefaults
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Connect directly when the invoking user has a Postgres role with the rights
# this script needs; that path involves no sudo and so no password prompt. Fall
# back to sudo -u postgres where that role does not exist, so the script keeps
# working on a fresh machine.
#
# -w on the probe matters: without it psql prompts for a password and the script
# hangs instead of falling through to the sudo path.
if psql -w -d postgres -tAc 'select 1' >/dev/null 2>&1; then
  PSQL=(psql -v ON_ERROR_STOP=1 -q)
  PG_PROVE=(pg_prove)
  echo "==> Connecting as $(whoami)"
else
  PSQL=(sudo -u postgres psql -v ON_ERROR_STOP=1 -q)
  PG_PROVE=(sudo -u postgres pg_prove)
  echo "==> Connecting as postgres via sudo"
fi

echo "==> Rebuilding database: $DB"
"${PSQL[@]}" -d postgres -c "drop database if exists $DB;"
"${PSQL[@]}" -d postgres -c "create database $DB;"
"${PSQL[@]}" -d "$DB" -c "create extension if not exists postgis; create extension if not exists pgtap;"

MIGERR=$(mktemp)
BOOTSTRAP=$(mktemp)
trap 'rm -f "$MIGERR" "$BOOTSTRAP"' EXIT

echo "==> Applying local auth shim"
cp "$ROOT/supabase/tests/00_bootstrap_local.sql" "$BOOTSTRAP"
if [ "$NO_DEFAULT_GRANTS" = 1 ]; then
  echo "    (without the old default grants)"
  sed -i '/^alter default privileges in schema public$/,/;$/d' "$BOOTSTRAP"
  if grep -qiE '^[[:space:]]*alter default privileges' "$BOOTSTRAP"; then
    echo "Could not strip the default grants from 00_bootstrap_local.sql" >&2
    exit 1
  fi
fi
"${PSQL[@]}" -d "$DB" -f "$BOOTSTRAP"

echo "==> Applying migrations"
for migration in "$ROOT"/supabase/migrations/*.sql; do
  echo "    - $(basename "$migration")"
  if ! "${PSQL[@]}" -d "$DB" -f "$migration" 2>"$MIGERR"; then
    # Some extensions (pg_net) ship only on hosted Supabase and have no local
    # build. Skipping those keeps the suite runnable here instead of aborting
    # the whole run; 00_bootstrap_local.sql stubs the surfaces they provide.
    if grep -q 'is not available' "$MIGERR"; then
      echo "      (skipped: needs a Supabase-hosted extension unavailable locally)"
    else
      cat "$MIGERR" >&2
      exit 1
    fi
  fi
done

echo "==> Applying seed"
"${PSQL[@]}" -d "$DB" -f "$ROOT/supabase/seed.sql"

if [ "$NO_DEFAULT_GRANTS" = 1 ]; then
  echo "==> Scanning app code for tables and functions"
  # Every table the mobile app and admin site name with .from('...') must be
  # readable by authenticated (whole table or some columns), and every quoted
  # name in their code that is a function here must be callable by it.
  # Writes, Edge Functions and policy reads are pinned in the pgTAP file.
  APPS=("$ROOT/apps/mobile/lib" "$ROOT/apps/admin_web/lib")
  TABLES=$(grep -rhoE "\.from\('[a-z_]+'\)" "${APPS[@]}" --include='*.dart' \
    | sed -E "s/.*'([a-z_]+)'.*/\1/" | sort -u | paste -sd, -)
  NAMES=$(grep -rhoE "'[a-z_]{4,}'" "${APPS[@]}" --include='*.dart' \
    | tr -d "'" | sort -u | paste -sd, -)
  SCAN=$("${PSQL[@]}" -d "$DB" -tA -v tables="$TABLES" -v names="$NAMES" <<'SQL'
select 'table ' || t || ' is not readable by authenticated'
  from unnest(string_to_array(:'tables', ',')) t
 where to_regclass('public.' || t) is null
    or not has_any_column_privilege('authenticated', ('public.' || t)::regclass, 'select');
select distinct 'function ' || p.proname || ' is not callable by authenticated'
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace
   and p.proname = any (string_to_array(:'names', ','))
   and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
   and not has_function_privilege('authenticated', p.oid, 'execute')
   and p.prorettype <> 'trigger'::regtype;
SQL
)
  if [ -n "$SCAN" ]; then
    echo "$SCAN" | sed 's/^/    FAIL /' >&2
    exit 1
  fi
  echo "    $(echo "$TABLES" | tr ',' '\n' | wc -l) tables and the app's functions are reachable"

  echo "==> Running privilege check"
  "${PG_PROVE[@]}" --failures -d "$DB" "$ROOT/supabase/tests/grants/no_default_grants.sql"
  exit 0
fi

echo "==> Running pgTAP suite"
shopt -s nullglob
tests=("$ROOT"/supabase/tests/*_test.sql)
if [ ${#tests[@]} -eq 0 ]; then
  echo "    (no *_test.sql files found)"
  exit 0
fi
"${PG_PROVE[@]}" --failures -d "$DB" "${tests[@]}"
