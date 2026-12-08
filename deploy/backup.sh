#!/usr/bin/env bash
# Nightly Postgres dump to S3. Usage: backup.sh [daily|predeploy]
set -euo pipefail
APP=/opt/ledger; cd "$APP"
KIND="${1:-daily}"
REGION="$(cat $APP/region)"; BUCKET="$(cat $APP/backup_bucket)"
set -a; . ./.env; set +a
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
docker compose exec -T db pg_dump -U ledger -d ledger --format=custom --no-owner \
  | aws s3 cp - "s3://$BUCKET/$KIND/ledger-$STAMP.dump" --region "$REGION" --only-show-errors
echo "backup ok: s3://$BUCKET/$KIND/ledger-$STAMP.dump"
