#!/usr/bin/env bash
# Exercise 5 - operations: scaling workers and APIs behind a proxy, logs, exec, one-off tasks,
# graceful stop, and down versus down -v
set -euo pipefail
export MSYS_NO_PATHCONV=1
DEVNULL=/dev/null; [ -n "${MSYSTEM:-}" ] && DEVNULL=NUL   # native curl.exe cannot open /dev/null
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
cd "$HERE/../../exercises/05-operations"
cp .env.example .env
URL="http://127.0.0.1:18500"
FIX=(-f compose.yaml -f "$HERE/compose.fix.yaml")

docker compose "${FIX[@]}" down -v >/dev/null 2>&1 || true
docker compose down -v >/dev/null 2>&1 || true
docker compose up -d --wait >/dev/null 2>&1

post_jobs() { for i in $(seq 1 "$1"); do curl -s -o "$DEVNULL" -X POST -H 'content-type: application/json' -d "{\"text\":\"job $i of $1\"}" "$URL/jobs"; done; }
queued() { docker compose exec -T db psql -U jobs -d jobs -tAc "select count(*) from jobs where status <> 'done'"; }
drain_time() { while [ "$(queued)" != 0 ]; do sleep 0.2; done; echo $(( $(date +%s%3N) - $1 )); }
served_by() { for _ in $(seq 1 "$1"); do curl -s "$URL/" | sed -nE 's/.*"servedBy":"([^"]+)".*/\1/p'; echo; done | grep . | sort | uniq -c | awk '{printf "%s=%s ", $2, $1} END {print ""}'; }
replicas_seen() { for _ in $(seq 1 9); do curl -s "$URL/" | sed -nE 's/.*"servedBy":"([^"]+)".*/\1/p'; echo; done | grep . | sort -u | wc -l | tr -d ' '; }
wait_replicas() { local s; s=$(date +%s); until [ "$(replicas_seen)" -ge "$1" ]; do [ $(( $(date +%s) - s )) -gt 90 ] && { echo "never"; return; }; sleep 1; done; echo "$(( $(date +%s) - s )) s"; }

# 1. Scale the worker: 30 jobs of 200 ms each
for n in 1 3; do
  docker compose up -d --wait --scale worker=$n >/dev/null 2>&1
  start=$(date +%s%3N); post_jobs 30
  echo "workers=$n: 30 jobs (200 ms each) posted and drained in $(drain_time "$start") ms"
done
docker compose exec -T db psql -U jobs -d jobs -tAc \
  "select processed_by, count(*) from jobs where id > 30 group by 1 order by 1" | sed 's/^/   /'

# 2. Scale the API behind nginx, with the starter proxy configuration
docker compose up -d --wait --scale api=3 >/dev/null 2>&1
echo "starter proxy, api=3, 30 requests:       $(served_by 30)"
docker compose restart proxy >/dev/null 2>&1; sleep 2
echo "starter proxy after restart, 30 requests: $(served_by 30)"

# 3. The fix: re-resolving upstream with a shared zone. Apply it with one API replica, let the
#    proxy settle, then scale. (Recreating the proxy while replicas are being removed can make its
#    first lookup fail, and nginx then waits much longer than valid=5s before retrying.)
docker compose up -d --wait --scale api=1 >/dev/null 2>&1
docker compose "${FIX[@]}" up -d --wait >/dev/null 2>&1; sleep 10
docker compose "${FIX[@]}" up -d --wait --scale api=3 >/dev/null 2>&1
echo "fixed proxy, api=3, all replicas in rotation after: $(wait_replicas 3)"
echo "fixed proxy, api=3, 90 requests:         $(served_by 90)"
docker compose "${FIX[@]}" up -d --wait --scale api=1 >/dev/null 2>&1; sleep 6
echo "fixed proxy, back to api=1, status codes: $(for _ in $(seq 1 10); do curl -s -o "$DEVNULL" -w '%{http_code} ' "$URL/"; done)"

# 4. A second proxy cannot bind the same host port
echo "scale proxy=2: $(docker compose "${FIX[@]}" up -d --scale proxy=2 2>&1 | grep -oiE 'port is already allocated|address already in use|Bind for [^ ]+ failed' | head -1 || true)"
docker compose "${FIX[@]}" up -d --scale proxy=1 >/dev/null 2>&1 || true

# 5. Logs, exec and one-off tasks
docker compose logs --no-log-prefix --tail 1 worker
docker compose exec -T api node -e "console.log('exec as uid', process.getuid())"
docker compose run --rm migrate 2>&1 | grep -o '"jobs":[0-9]*,"msg":"[^"]*"'
echo "one-off containers left behind: $(docker ps -aq --filter label=com.docker.compose.project=week05-ops --filter label=com.docker.compose.oneoff=True | wc -l)"

# 6. Graceful stop: how long does each service take to stop?
for s in worker api; do
  start=$(date +%s%3N); docker compose stop "$s" >/dev/null 2>&1
  echo "stop $s: $(( $(date +%s%3N) - start )) ms"
  for id in $(docker compose ps -aq "$s"); do
    echo "   $(docker inspect -f '{{.Name}} exit={{.State.ExitCode}}' "$id") last log: $(docker logs --tail 1 "$id" 2>&1 | sed -nE 's/.*"msg":"([^"]+)".*/\1/p')"
  done
done

# 7. down keeps volumes; down -v deletes them
docker compose "${FIX[@]}" down >/dev/null 2>&1
echo "after down:    $(docker volume ls -q --filter label=com.docker.compose.project=week05-ops | tr '\n' ' ')"
docker compose "${FIX[@]}" up -d --wait >/dev/null 2>&1
echo "jobs still there after down + up: $(docker compose exec -T db psql -U jobs -d jobs -tAc 'select count(*) from jobs')"
docker compose "${FIX[@]}" down -v >/dev/null 2>&1
echo "after down -v: [$(docker volume ls -q --filter label=com.docker.compose.project=week05-ops | tr '\n' ' ')]"

rm -f .env
