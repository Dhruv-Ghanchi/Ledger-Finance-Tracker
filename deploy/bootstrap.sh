#!/usr/bin/env bash
# One-time host setup. Paste as EC2 "User data" (Amazon Linux 2023, arm64) or run once as root.
# Edit the two values below first.
set -euo pipefail
REGION="ap-south-1"                 # <- your project's selected Region
BACKUP_BUCKET="ledger-staging-backups-CHANGE-ME"

dnf -y update
dnf -y install docker python3
systemctl enable --now docker
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-aarch64" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# 2 GB swap: protects the 2 GB instance from OOM during OCR spikes
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

mkdir -p /opt/ledger
echo "$REGION" > /opt/ledger/region
echo "$BACKUP_BUCKET" > /opt/ledger/backup_bucket

# Scheduled jobs (systemd timers; times are UTC)
unit() { # name, schedule, command
cat > /etc/systemd/system/ledger-$1.service <<UNIT
[Unit]
Description=Ledger $1
[Service]
Type=oneshot
WorkingDirectory=/opt/ledger
ExecStart=/bin/bash -lc 'set -a; . ./.env; set +a; export API_IMAGE=\$(cat .current_image); $3'
UNIT
cat > /etc/systemd/system/ledger-$1.timer <<UNIT
[Unit]
Description=Ledger $1 timer
[Timer]
OnCalendar=$2
Persistent=true
[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload; systemctl enable ledger-$1.timer
}
unit backup "*-*-* 21:30:00" "/opt/ledger/backup.sh daily"                                     # 03:00 IST
unit expire "*-*-* 18:35:00" "docker compose run --rm api python expire.py"                      # 00:05 IST
unit purge  "Sun *-*-* 22:00:00" "docker compose run --rm api python deactivate_inactive_users.py"  # Mon 03:30 IST
echo "bootstrap done"
