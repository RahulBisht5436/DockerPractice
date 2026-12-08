#!/usr/bin/env bash
# The Week 03 + 04 way: the jobs stack as hand-written docker commands.
# Exercise 1 asks you to express exactly this as a compose.yaml.
#   ./manual-stack.sh up      start everything
#   ./manual-stack.sh down    remove containers and networks (keeps the volume)
#   ./manual-stack.sh purge   also remove the volume
set -euo pipefail
export MSYS_NO_PATHCONV=1

PGPASSWORD="${PGPASSWORD:?set PGPASSWORD first, e.g. PGPASSWORD=change-me-local-only ./manual-stack.sh up}"
L=(--label course=docker-practice)
IMAGE=week05-jobs:1.0
APP_ENV=(-e PGHOST=db -e PGUSER=jobs -e PGDATABASE=jobs -e "PGPASSWORD=$PGPASSWORD" -e REDIS_URL=redis://redis:6379)

down() {
  docker rm -f w5m-api w5m-worker w5m-db w5m-redis >/dev/null 2>&1 || true
  docker network rm w5m-front w5m-back >/dev/null 2>&1 || true
}

wait_healthy() {
  for _ in $(seq 1 60); do
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null)" = healthy ] && return 0
    sleep 1
  done
  echo "$1 did not become healthy" >&2; return 1
}

up() {
  docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -q -t "$IMAGE" "$(dirname "$0")/../app" >/dev/null

  docker network create "${L[@]}" w5m-front >/dev/null
  docker network create "${L[@]}" --internal w5m-back >/dev/null
  docker volume create "${L[@]}" w5m-pgdata >/dev/null

  docker run -d "${L[@]}" --name w5m-db --network w5m-back --network-alias db \
    -e POSTGRES_USER=jobs -e POSTGRES_DB=jobs -e "POSTGRES_PASSWORD=$PGPASSWORD" \
    -v w5m-pgdata:/var/lib/postgresql \
    --health-cmd 'pg_isready -h 127.0.0.1 -U jobs -d jobs' --health-interval 2s --health-retries 15 \
    --restart unless-stopped postgres:18-alpine >/dev/null

  docker run -d "${L[@]}" --name w5m-redis --network w5m-back --network-alias redis \
    --health-cmd 'redis-cli ping' --health-interval 2s --health-retries 10 \
    --restart unless-stopped redis:8-alpine redis-server --appendonly yes >/dev/null

  wait_healthy w5m-db
  wait_healthy w5m-redis

  docker run --rm "${L[@]}" --network w5m-back "${APP_ENV[@]}" -e SERVICE_NAME=migrate "$IMAGE" node src/migrate.js >/dev/null

  docker run -d "${L[@]}" --name w5m-api --network w5m-front --network-alias api \
    "${APP_ENV[@]}" -e SERVICE_NAME=api -p 127.0.0.1:18510:3000 \
    --restart unless-stopped "$IMAGE" >/dev/null
  docker network connect --alias api w5m-back w5m-api

  docker run -d "${L[@]}" --name w5m-worker --network w5m-back \
    "${APP_ENV[@]}" -e SERVICE_NAME=worker -e WORK_MS=200 \
    --restart unless-stopped "$IMAGE" node src/worker.js >/dev/null

  echo "manual stack up: http://127.0.0.1:18510/ready"
}

case "${1:-up}" in
  up) down; up ;;
  down) down ;;
  purge) down; docker volume rm w5m-pgdata >/dev/null 2>&1 || true ;;
  *) echo "usage: $0 up|down|purge" >&2; exit 2 ;;
esac
