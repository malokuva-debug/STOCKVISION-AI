#!/usr/bin/env bash
# Sets up the one recorder server that reads all camera links, or updates it. Used by .github/workflows/recorder.yml.
# Needs: SUPABASE_ACCESS_TOKEN, PROJECT_REF, RECORDER_HOST and RECORDER_PASSWORD or RECORDER_SSH_KEY. Optional: RECORDER_USER (root).
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
user=${RECORDER_USER:-root}
[[ ${RECORDER_HOST:-} =~ ^[A-Za-z0-9.:-]+$ && $user =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "::error::RECORDER_HOST has to be the address of the server only, for example 203.0.113.7"; exit 1; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; chmod 700 "$work"
q() {  # q <sql> : runs it, prints the JSON result
  local code; code=$(jq -n --arg q "$1" '{query: $q}' | curl -sS -o "$work/out" -w '%{http_code}' -X POST -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H 'Content-Type: application/json' --data-binary @- "https://api.supabase.com/v1/projects/$PROJECT_REF/database/query")
  [[ $code == 2* ]] || { echo "::error::Database refused (HTTP $code): $(head -c 400 "$work/out")" >&2; return 1; }
  cat "$work/out"
}
[[ $(q "select exists (select 1 from deploy.applied where name = '0021_camera_links') as ok" | jq -r '.[0].ok') == true ]] || { echo "::error::Run \"Deploy to Supabase\" first."; exit 1; }

# The server's identity is remembered at the first setup. Later a different machine at this address gets neither password nor key.
q "create table if not exists deploy.recorder_hosts (host text primary key, host_key text not null, at timestamptz not null default now())" > /dev/null
key=$(ssh-keyscan -T 15 -t ed25519 "$RECORDER_HOST" 2>/dev/null | awk '$2 == "ssh-ed25519" && $3 ~ /^[A-Za-z0-9+\/=]+$/ {print $2" "$3; exit}')
[[ -n $key ]] || { echo "::error::The server $RECORDER_HOST does not answer on port 22."; exit 1; }
known=$(q "select host_key from deploy.recorder_hosts where host = '$RECORDER_HOST'" | jq -r '.[0].host_key // empty')
if [[ -n $known && $known != "$key" ]]; then echo "::error::The server at $RECORDER_HOST is not the one that was set up before. If you reinstalled it, run this in the Supabase SQL editor and try again: delete from deploy.recorder_hosts where host = '$RECORDER_HOST'"; exit 1; fi
echo "$RECORDER_HOST $key" > "$work/known"

opts=(-o UserKnownHostsFile="$work/known" -o StrictHostKeyChecking=yes -o HostKeyAlgorithms=ssh-ed25519 -o ConnectTimeout=20 -o ServerAliveInterval=20)
if [[ -n ${RECORDER_SSH_KEY:-} ]]; then
  (umask 077; printf '%s\n' "$RECORDER_SSH_KEY" | tr -d '\r' > "$work/id"); run=(ssh -i "$work/id" -o BatchMode=yes "${opts[@]}" "$user@$RECORDER_HOST")
elif [[ -n ${RECORDER_PASSWORD:-} ]]; then
  command -v sshpass > /dev/null || sudo apt-get install -yq sshpass > /dev/null
  export SSHPASS="$RECORDER_PASSWORD"; run=(sshpass -e ssh -o PreferredAuthentications=password,keyboard-interactive "${opts[@]}" "$user@$RECORDER_HOST")
else echo "::error::Add the repository secret RECORDER_PASSWORD or RECORDER_SSH_KEY."; exit 1; fi
sudo=""; [[ $user == root ]] || sudo="sudo -n"
"${run[@]}" "$sudo true" || { echo "::error::Sign-in to the server failed. Check RECORDER_USER and the password or key."; exit 1; }
q "insert into deploy.recorder_hosts (host, host_key) values ('$RECORDER_HOST', '$key') on conflict (host) do nothing" > /dev/null

# A new key for the recorder at every run. It exists only on the server; the database knows its hash.
token=$(openssl rand -hex 32); echo "::add-mask::$token"
mkdir "$work/pack"; cp -r "$root/gateway/stockvision_gateway" "$root/gateway/install.sh" "$work/pack/"; rm -rf "$work/pack/stockvision_gateway/__pycache__"
(umask 077; jq -n --arg t "$token" --arg u "https://$PROJECT_REF.supabase.co" '{supabase_url: $u, gateway_id: "cloud-recorder", gateway_token: $t, data_dir: "/var/lib/stockvision", public_only: true}' > "$work/pack/config.json")
hash=$(printf %s "$token" | sha256sum | cut -d' ' -f1)
tar -C "$work/pack" -cz . | "${run[@]}" "set -e; d=\$(mktemp -d); tar -xz --no-same-owner -C \$d; $sudo bash \$d/install.sh \$d/config.json; $sudo rm -rf \$d"
q "update public.camera_gateways set token_hash = '$hash' where id = 'cloud-recorder'" > /dev/null
"${run[@]}" "$sudo systemctl restart stockvision"
for _ in $(seq 1 12); do
  sleep 5
  if [[ $(q "select coalesce(last_seen_at > now() - interval '30 seconds', false) as ok from public.camera_gateways where id = 'cloud-recorder'" | jq -r '.[0].ok') == true ]]; then echo "Done: the recorder is running and connected."; exit 0; fi
done
echo "::error::The recorder was installed but has not reported yet. Its last messages:"; "${run[@]}" "$sudo journalctl -u stockvision -n 20 --no-pager" || true; exit 1
