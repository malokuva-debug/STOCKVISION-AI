#!/usr/bin/env bash
# Deploys the database and server functions to one Supabase project. Used by .github/workflows/deploy-supabase.yml.
# Needs: SUPABASE_ACCESS_TOKEN, PROJECT_REF. Optional: EMPLOYEE_JWT_SECRET.
# The first run installs supabase/schema.sql, which DROPS existing tables, so it only runs when there is no
# public.locations table. Later runs apply only migrations that were not applied yet.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
sql() {  # sql <file> : runs the file, prints the JSON result
  local out code
  out=$(mktemp)
  code=$(jq -Rs '{query: .}' < "$1" | curl -sS -o "$out" -w '%{http_code}' -X POST -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" \
    -H 'Content-Type: application/json' --data-binary @- "https://api.supabase.com/v1/projects/$PROJECT_REF/database/query")
  if [[ $code != 2* ]]; then echo "::error::SQL failed (HTTP $code): $(head -c 800 "$out")" >&2; return 1; fi
  cat "$out"
}
q() { local f; f=$(mktemp); printf '%s' "$1" > "$f"; sql "$f"; }

q "create schema if not exists deploy; revoke all on schema deploy from public;
   create table if not exists deploy.applied (name text primary key, at timestamptz not null default now());" > /dev/null
if [[ $(q "select to_regclass('public.locations') is null as empty" | jq -r '.[0].empty') == true ]]; then
  echo "Empty database: installing the base schema"
  sql "$root/supabase/schema.sql" > /dev/null
  q "insert into deploy.applied (name) values ('0001_base') on conflict do nothing" > /dev/null
elif [[ $(q "select count(*)::int as n from deploy.applied" | jq -r '.[0].n') == 0 ]]; then
  echo "::error::This database already has tables that this script did not create. Nothing was changed."; exit 1
fi
for f in "$root"/backend/supabase/migrations/*.sql; do
  name=$(basename "$f" .sql); [[ $name == 0001_* ]] && continue
  if [[ $(q "select count(*)::int as n from deploy.applied where name = '$name'" | jq -r '.[0].n') != 0 ]]; then echo "already applied: $name"; continue; fi
  t=$(mktemp); { echo 'begin;'; cat "$f"; printf "\ninsert into deploy.applied (name) values ('%s');\ncommit;\n" "$name"; } > "$t"
  sql "$t" > /dev/null; echo "applied: $name"
done

cd "$root/backend"
# CLI 3 changes a hosted project only when the command itself says yes; nobody can answer a question in a workflow.
# Starting this workflow by hand is that decision.
export SUPABASE_YES=1
remote="--remote=$PROJECT_REF"
# stops here when the answer is not a list: guessing could replace the PIN key below
have=$(supabase secrets list "$remote" -o json | jq -r 'if type == "array" then .[].name else error("unexpected secrets list") end')
# generated once and never replaced: a new PIN_PEPPER would invalidate every worker PIN
grep -qx PIN_PEPPER <<< "$have" || supabase secrets set "$remote" PIN_PEPPER="$(openssl rand -hex 32)" > /dev/null
if [[ -n ${EMPLOYEE_JWT_SECRET:-} ]]; then supabase secrets set "$remote" EMPLOYEE_JWT_SECRET="$EMPLOYEE_JWT_SECRET" > /dev/null
elif ! grep -qx EMPLOYEE_JWT_SECRET <<< "$have"; then echo "::warning::EMPLOYEE_JWT_SECRET is not set: worker PIN sign-in stays off, everything else works."; fi
sweeper=$(openssl rand -hex 32); echo "::add-mask::$sweeper"
supabase secrets set "$remote" SWEEPER_KEY="$sweeper" > /dev/null
supabase functions deploy "$remote" --use-api

# every 5 minutes: delete expired recordings and activities; every hour: start the next month of subscriptions with auto-renew
q "create extension if not exists pg_cron; create extension if not exists pg_net;
   delete from vault.secrets where name = 'sweeper_key';
   select vault.create_secret('$sweeper', 'sweeper_key');
   select cron.schedule('stockvision-retention', '*/5 * * * *', \$cron\$
     select net.http_post(url := 'https://$PROJECT_REF.supabase.co/functions/v1/retention-sweeper', body := '{}'::jsonb,
       headers := jsonb_build_object('Content-Type', 'application/json', 'x-sweeper-key', (select decrypted_secret from vault.decrypted_secrets where name = 'sweeper_key')))
   \$cron\$);
   select cron.schedule('stockvision-subscriptions', '17 * * * *', 'select private.renew_subscriptions()');" > /dev/null
# Sign-in rules: no registration, no Google, invitations and password emails with a code that works for 24 hours.
# Google is only switched off when a Super Admin can sign in with a password, so nobody gets locked out of the platform.
google=false
if [[ $(q "select exists (select 1 from auth.users where raw_app_meta_data->>'platform_role' = 'super_admin' and coalesce(encrypted_password, '') <> '' and email_confirmed_at is not null) as ok" | jq -r '.[0].ok') != true ]]; then
  google=null; echo "::warning::No Super Admin has a password yet, so sign-in with Google was left as it is."; fi
auth=$(jq -n --argjson google "$google" --rawfile invite "$root/backend/deploy/mail/invite.html" --rawfile recovery "$root/backend/deploy/mail/recovery.html" --arg ref "$PROJECT_REF" \
  '{disable_signup: true, external_email_enabled: true, mailer_otp_exp: 86400, external_google_enabled: $google, mailer_subjects_invite: "Your STOCKVISION GO account", mailer_subjects_recovery: "Choose a new password",
    mailer_templates_invite_content: ($invite | gsub("PROJECT_REF"; $ref)), mailer_templates_recovery_content: ($recovery | gsub("PROJECT_REF"; $ref))} | with_entries(select(.value != null))')
if [[ -n ${SMTP_USER:-} && -n ${SMTP_PASS:-} ]]; then
  auth=$(jq --arg host "${SMTP_HOST:-smtp.gmail.com}" --arg port "${SMTP_PORT:-465}" --arg user "$SMTP_USER" --arg pass "$SMTP_PASS" --arg from "${SMTP_FROM:-$SMTP_USER}" \
    '. + {smtp_host: $host, smtp_port: $port, smtp_user: $user, smtp_pass: $pass, smtp_admin_email: $from, smtp_sender_name: "STOCKVISION GO", rate_limit_email_sent: 30}' <<< "$auth")
else echo "::warning::SMTP_USER and SMTP_PASS are not set: Supabase then only emails members of your own Supabase team. Share the invitation link from the app instead."; fi
out=$(mktemp); code=$(curl -sS -o "$out" -w '%{http_code}' -X PATCH -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H 'Content-Type: application/json' --data-binary @- "https://api.supabase.com/v1/projects/$PROJECT_REF/config/auth" <<< "$auth")
if [[ $code != 2* ]]; then echo "::error::The sign-in settings were not saved (HTTP $code): $(jq -r '.message // empty' "$out" 2>/dev/null | head -c 500)"; exit 1; fi
echo "Done: database, functions and the 48-hour cleanup are live."
