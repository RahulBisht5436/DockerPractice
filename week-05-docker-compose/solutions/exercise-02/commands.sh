#!/usr/bin/env bash
# Exercise 2 - startup ordering: reproduce, fix with healthchecks AND application retry, then prove
# why both are needed.
set -euo pipefail
export MSYS_NO_PATHCONV=1
export PGPASSWORD="${PGPASSWORD:-change-me-local-only}"
DEVNULL=/dev/null; [ -n "${MSYSTEM:-}" ] && DEVNULL=NUL
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"   # C:/... under Git Bash, for docker.exe
STARTER="$HERE/../../exercises/02-startup/compose.yaml"
FIXED="$HERE/compose.yaml"
URL="http://127.0.0.1:${API_PORT:-18520}"
states() { docker compose -f "$1" ps -a --format '  {{.Service}}: {{.State}} (exit {{.ExitCode}})' | sort; }
code() { curl -s -o "$DEVNULL" -w '%{http_code}' -m 2 "$URL$1" || true; }

docker compose -f "$STARTER" down -v >/dev/null 2>&1 || true

# 1. Reproduce: a fresh volume, bare depends_on
docker compose -f "$STARTER" up -d >/dev/null 2>&1; sleep 8
echo "starter, first up:";  states "$STARTER"
docker compose -f "$STARTER" logs --no-log-prefix api 2>&1 | grep -oE '"code":"[A-Z]+".*"msg":"[^"]+"' | tail -1 || true
echo "postgres 'ready to accept connections' lines: $(docker compose -f "$STARTER" logs db 2>&1 | grep -c 'ready to accept connections')"
docker compose -f "$STARTER" up -d >/dev/null 2>&1; sleep 5
echo "starter, second up:"; states "$STARTER"
docker compose -f "$STARTER" down -v >/dev/null 2>&1

# 2. Fixed: health-gated startup on a fresh volume
start=$(date +%s)
docker compose -f "$FIXED" up -d --wait >/dev/null 2>&1
echo "fixed, first up (--wait returned after $(( $(date +%s) - start ))s):"; states "$FIXED"
echo "POST /jobs -> $(curl -s -o "$DEVNULL" -w '%{http_code}' -X POST -H 'content-type: application/json' -d '{"text":"ordered"}' "$URL/jobs")"

# 3. A 5-second database outage while the API runs: Compose ordering plays no part here.
#    Status codes are printed as runs, e.g. 200x8 means eight 200s in a row.
runs() { awk '{ if ($1 == p) n++; else { if (p != "") printf "%sx%d ", p, n; p = $1; n = 1 } } END { printf "%sx%d\n", p, n }'; }
( for _ in $(seq 1 60); do code /jobs; echo; sleep 0.2; done ) > "${TMPDIR:-/tmp}/w5-ex2-codes" &
sleep 2; docker compose -f "$FIXED" stop db >/dev/null 2>&1; sleep 5; docker compose -f "$FIXED" start db >/dev/null 2>&1; wait
echo "GET /jobs across a db outage: $(runs < "${TMPDIR:-/tmp}/w5-ex2-codes")"
echo "api restarts during the outage: $(docker inspect -f '{{.RestartCount}}' "$(docker compose -f "$FIXED" ps -q api)")"

# 4. Startup with no ordering at all: what a Docker daemon restart or host reboot does.
#    Restart policies bring containers back with no regard for depends_on. Here the API starts
#    20 s before the database.
for attempts in 1 15; do
  DB_CONNECT_ATTEMPTS=$attempts docker compose -f "$FIXED" up -d --wait >/dev/null 2>&1
  api=$(docker compose -f "$FIXED" ps -q api); db=$(docker compose -f "$FIXED" ps -q db)
  docker stop "$api" "$db" >/dev/null
  docker start "$api" >/dev/null; sleep 20; docker start "$db" >/dev/null; sleep 15
  echo "DB_CONNECT_ATTEMPTS=$attempts: api restarts=$(docker inspect -f '{{.RestartCount}}' "$api"), state=$(docker inspect -f '{{.State.Status}}' "$api"), /ready=$(code /ready)"
  docker logs "$api" 2>&1 | grep -oE '"attempt":[0-9]+,"of":[0-9]+' | tail -1 || true
done

docker compose -f "$FIXED" down -v >/dev/null 2>&1
