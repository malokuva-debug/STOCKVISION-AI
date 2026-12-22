#!/usr/bin/env bash
# Installs or updates the STOCKVISION GO recorder on Debian or Ubuntu. Called by backend/deploy/recorder.sh, which also creates the config.
# Usage: sudo bash gateway/install.sh <config.json>      (the file is moved away, it holds the recorder's key)
set -euo pipefail
[[ $EUID == 0 && -f ${1:-} ]] || { echo "Usage: sudo bash gateway/install.sh <config.json>"; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
export DEBIAN_FRONTEND=noninteractive
apt-get -o DPkg::Lock::Timeout=300 update -q && apt-get -o DPkg::Lock::Timeout=300 install -yq ffmpeg python3 ca-certificates
id stockvision >/dev/null 2>&1 || useradd --system --home /var/lib/stockvision --shell /usr/sbin/nologin stockvision
install -d -o stockvision -g stockvision -m 700 /var/lib/stockvision /etc/stockvision
install -o stockvision -g stockvision -m 600 "$1" /etc/stockvision/config.json && rm -f "$1"
rm -rf /opt/stockvision && mkdir -p /opt/stockvision && cp -r "$here/stockvision_gateway" /opt/stockvision/
cat > /etc/systemd/system/stockvision.service <<'UNIT'
[Unit]
Description=STOCKVISION GO recorder
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=0
[Service]
Type=notify
User=stockvision
WorkingDirectory=/opt/stockvision
ExecStart=/usr/bin/python3 -m stockvision_gateway.agent /etc/stockvision/config.json
Restart=always
RestartSec=3
WatchdogSec=180
UMask=0077
NoNewPrivileges=yes
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=yes
ProtectProc=invisible
ProtectKernelTunables=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
PrivateDevices=yes
PrivateTmp=yes
ReadWritePaths=/var/lib/stockvision
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload && systemctl enable stockvision && systemctl restart stockvision
sleep 4; systemctl is-active stockvision
