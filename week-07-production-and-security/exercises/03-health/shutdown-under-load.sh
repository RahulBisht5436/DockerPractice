#!/usr/bin/env bash
# Exercise 3 part C: stop the API while requests are in flight, and count what the clients saw.
#
#   ./shutdown-under-load.sh [extra compose files...]
#
# Sends 20 concurrent GET /slow?ms=3000 requests straight to the API (each takes 3 s), waits 1 s so
# that all of them are in flight, then stops the API and times the stop. A graceful shutdown finishes
# all 20 with 200; an abrupt one turns them into connection errors.
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
FILES=(-f "$HERE/../stack/compose.yaml")
for extra in "$@"; do FILES+=(-f "$extra"); done
dc() { docker compose "${FILES[@]}" "$@"; }

dc up -d --wait api >/dev/null 2>&1
API=$(dc ps -q api | head -1)
echo "api command: $(docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' "$API")"
echo "stop signal: $(docker inspect -f '{{if .Config.StopSignal}}{{.Config.StopSignal}}{{else}}SIGTERM{{end}}' "$API"), grace period: $(docker inspect -f '{{if .Config.StopTimeout}}{{.Config.StopTimeout}}{{else}}10{{end}}' "$API") s"

out=$(mktemp)
# --duration 1: each of the 20 workers sends one 3 s request and does not start another.
dc run --rm --no-deps -T load --url "http://api:3000/slow?ms=3000" --concurrency 20 --duration 1 --timeout 15000 > "$out" 2>/dev/null &
load_pid=$!
sleep 2.5   # container start for the load generator, plus time for all 20 requests to be accepted

t0=$(date +%s.%N)
dc stop api >/dev/null 2>&1
t1=$(date +%s.%N)
wait "$load_pid" || true

echo "stop took:   $(awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.1f s", b - a }')"
echo "api exit:    $(docker inspect -f '{{.State.ExitCode}}' "$API")"
echo "clients saw: $(sed -E 's/.*"statuses":(\{[^}]*\}),"errors":(\{[^}]*\}).*/statuses \1 errors \2/' "$out")"
echo "api log:"
logged=$(dc logs --no-log-prefix api 2>/dev/null | grep -E '"msg":"(SIGTERM|shutdown)|^api exited' | tail -3 || true)
[ -n "$logged" ] || echo "  (nothing: the API never logged a shutdown)"
echo "$logged" | while IFS= read -r line; do
  [ -n "$line" ] || continue
  msg=$(echo "$line" | sed -E 's/.*"msg":"([^"]*)".*/\1/')
  extra=$(echo "$line" | grep -oE '"(inFlight|drainedInMs)":[0-9]+' | tr -d '"' | tr '\n' ' ' || true)
  echo "  $msg ${extra}"
done
rm -f "$out"
dc up -d --wait api >/dev/null 2>&1
