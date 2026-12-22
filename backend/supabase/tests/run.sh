#!/usr/bin/env bash
# Runs the database tests on plain PostgreSQL 15+ (no Supabase needed), against BOTH ways a database can be set up:
#   migrations  = migrations/0001 .. 00NN
#   unified     = supabase/schema.sql + migrations/0002 .. 00NN     <- what the iOS app syncs with
# Usage: PGHOST=... PGUSER=postgres backend/supabase/tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; mig="$here/../migrations"; root="$here/../../.."
export PGOPTIONS="-c client_min_messages=error"
q() { psql -X -q -v ON_ERROR_STOP=1 "$@"; }
for base in migrations unified; do
  db="svtest_$base"
  q -d postgres -c "drop database if exists $db" -c "create database $db"
  q -d "$db" -f "$here/local/supabase_stub.sql"
  for f in "$mig"/*.sql; do
    # a database in use is not empty: 0022 meets a camera that was saved under 0021
    if [[ $(basename "$f") == 0022_* ]]; then q -d "$db" -c "insert into auth.users (id, email, raw_app_meta_data) values ('cccccccc-0000-0000-0000-000000000001', 'old@x', '{}');
      insert into public.locations (id, owner_id, code, name) values ('cccccccc-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000001', 'OLD', 'Old');
      insert into public.cameras (owner_id, location_id, name, kind, protocol, gateway_id) values ('cccccccc-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000002', 'Old', 'rtsp', 'rtsp', 'cloud-recorder');"; fi
    if [[ $base == unified && $(basename "$f") == 0001_* ]]; then q -d "$db" -f "$root/supabase/schema.sql"; continue; fi
    q -d "$db" --single-transaction -f "$f" || { echo "FAILED: $base $(basename "$f")"; exit 1; }
  done
  for f in 0014_owner_app 0015_venue_pin_and_simple_products 0016_platform_admin 0017_subscriptions_and_offline_cameras 0018_invited_customers 0019_own_email 0020_mail_ports_and_safe_updates 0021_camera_links 0022_venue_box_again 0023_web 0024_two_languages 0025_private_data_reports_delete; do q -d "$db" --single-transaction -f "$mig/$f.sql"; done   # must be safe to run twice
  q -d "$db" -c "update public.platform_settings set new_account_status = 'active', billing = '{\"trial_days\": 30}'"      # the older tests need open venues; subscriptions.sql resets this
  q -d "$db" -At -c "select case when count(*) = 1 then 'ok' end from public.cameras where name = 'Old' and gateway_id is null" | grep -qx ok || { echo "FAILED: $base, 0022 with a camera"; exit 1; }
  q -d "$db" -c "delete from public.locations where code = 'OLD'; delete from auth.users where email = 'old@x'; delete from public.owners where id = 'cccccccc-0000-0000-0000-000000000001'; delete from public.tenant_accounts where owner_id = 'cccccccc-0000-0000-0000-000000000001'"
  # Supabase loads "safeupdate" for app requests: update and delete need a where clause. Plain PostgreSQL does not, so look for it here.
  bad=$(q -d "$db" -At -c "select distinct p.proname || ': ' || left(trim(s), 120) from pg_proc p join pg_namespace n on n.oid = p.pronamespace, regexp_split_to_table(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), ';') s
    where n.nspname in ('public', 'private') and p.prolang in (select oid from pg_language where lanname in ('sql', 'plpgsql')) and s ~* '(\mupdate\s+(public|private|vault|auth)\.\w+(\s+\w+)?\s+set\M|\mdelete\s+from\M)' and s !~* '\mwhere\M'")
  [[ -z $bad ]] || { echo "FAILED: $base, update or delete without where:"; echo "$bad"; exit 1; }
  for t in isolation owner_app venue_pin platform_admin subscriptions invited own_email venue_box web private_data; do
    [[ $base == unified && $t == isolation ]] && continue    # its fixtures predate product_variants; owner_app covers both
    q -d "$db" -At -f "$here/$t.sql" > /tmp/svtest.out || { echo "FAILED: $base $t"; exit 1; }
    echo "$base / $t: $(tail -1 /tmp/svtest.out)"
  done
done
