#!/usr/bin/env bash
# Runs ON the server (triggered by GitHub Actions through AWS SSM Run Command).
# Usage: deploy.sh <image-ref>   e.g. ghcr.io/owner/ledger-api:sha-abc123
set -euo pipefail
IMAGE="${1:?image ref required}"
APP=/opt/ledger
ENV_NAME="${LEDGER_ENV:-staging}"
REGION="$(cat $APP/region)"
cd "$APP"

log() { echo "[deploy $(date -u +%H:%M:%S)] $*"; }

# 1. Secrets: SSM Parameter Store /ledger/<env>/<NAME> -> .env (never written to git or the image)
log "loading parameters /ledger/$ENV_NAME/"
aws ssm get-parameters-by-path --region "$REGION" --path "/ledger/$ENV_NAME/" \
  --with-decryption --recursive --query 'Parameters[].[Name,Value]' --output json \
| python3 -c '
import json,sys
for name,val in json.load(sys.stdin):
    key=name.rsplit("/",1)[1]
    val=val.replace("\n","\n")
    print(f"{key}={val}")' > .env.new
grep -q '^POSTGRES_PASSWORD=' .env.new || { echo "POSTGRES_PASSWORD parameter missing"; exit 1; }
grep -q '^API_DOMAIN=' .env.new || { echo "API_DOMAIN parameter missing"; exit 1; }
install -m 600 .env.new .env && rm -f .env.new
set -a; . ./.env; set +a

# 2. Registry login (read-only token) and pull
if [ -n "${GHCR_TOKEN:-}" ]; then
  echo "$GHCR_TOKEN" | docker login ghcr.io -u "${GHCR_USER:-ledger}" --password-stdin >/dev/null
fi
PREV="$(cat .current_image 2>/dev/null || true)"
export API_IMAGE="$IMAGE"
log "pulling $IMAGE"
docker compose pull api

# 3. Safety backup before schema migration, then migrate
docker compose up -d db
if [ -n "$PREV" ]; then log "pre-deploy backup"; "$APP/backup.sh" predeploy || log "WARN backup failed"; fi
log "running migrations"
docker compose run --rm api alembic upgrade head

# 4. Start and verify
docker compose up -d --remove-orphans
for i in $(seq 1 30); do
  if docker compose exec -T api curl -fsS http://127.0.0.1:8000/health/ready >/dev/null 2>&1; then
    echo "$IMAGE" > .current_image
    log "healthy: $IMAGE"
    docker image prune -af --filter "until=168h" >/dev/null || true
    exit 0
  fi
  sleep 4
done

# 5. Roll back the app container (DB migrations are NOT reverted; keep migrations backward-compatible)
log "UNHEALTHY - rolling back to ${PREV:-<none>}"
docker compose logs --tail 80 api || true
if [ -n "$PREV" ]; then API_IMAGE="$PREV" docker compose up -d api; fi
exit 1
