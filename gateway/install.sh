#!/usr/bin/env bash
# Installs the Gastro Smart camera box on Debian, Ubuntu or Raspberry Pi OS.  Usage: sudo bash gateway/install.sh
set -euo pipefail
[[ $EUID == 0 ]] || { echo "Run with sudo."; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
apt-get install -y ffmpeg python3 python3-venv curl
id stockvision >/dev/null 2>&1 || useradd --system --home /var/lib/stockvision --shell /usr/sbin/nologin stockvision
install -d -o stockvision -g stockvision -m 700 /var/lib/stockvision /etc/stockvision
rm -rf /opt/stockvision && mkdir -p /opt/stockvision && cp -r "$here/stockvision_gateway" /opt/stockvision/
python3 -m venv /opt/stockvision/python
# Recognition: opencv and two free models (Apache 2.0). Without them the box still records; run this script again to try once more.
recognition() {
  /opt/stockvision/python/bin/pip install --quiet --disable-pip-version-check "opencv-python-headless==4.10.0.84" "numpy>=1.26,<3" && bash "$here/models.sh" /opt/stockvision/models
}
recognition || echo "WARNING: recognition is not installed (no connection to the download?). The box records, but does not recognise products yet."
if [[ ! -f /etc/stockvision/config.json ]]; then
  read -rp "Gateway id (from the app): " id; read -rsp "Token (from the app, not shown while you paste): " token; echo
  python3 - "$here/config.example.json" "$id" 3<<<"$token" <<'PY'
import json, os, sys
c = json.load(open(sys.argv[1])); c["gateway_id"] = sys.argv[2].strip(); c["gateway_token"] = os.fdopen(3).read().strip()
with os.fdopen(os.open("/etc/stockvision/config.json", os.O_WRONLY | os.O_CREAT, 0o600), "w") as f: json.dump(c, f, indent=2)
PY
  chown stockvision:stockvision /etc/stockvision/config.json
fi
cat > /etc/systemd/system/stockvision.service <<'UNIT'
[Unit]
Description=Gastro Smart camera box
# starts right after power returns, with or without internet
StartLimitIntervalSec=0
[Service]
Type=notify
User=stockvision
WorkingDirectory=/opt/stockvision
ExecStart=/opt/stockvision/python/bin/python -m stockvision_gateway.agent /etc/stockvision/config.json
Restart=always
RestartSec=3
WatchdogSec=180
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ReadWritePaths=/var/lib/stockvision
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload && systemctl enable stockvision && systemctl restart stockvision
sleep 3; systemctl --no-pager --lines 5 status stockvision
