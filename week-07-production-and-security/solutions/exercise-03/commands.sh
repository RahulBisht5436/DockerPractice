#!/usr/bin/env bash
# Exercise 3 - health, restarts and shutdown.
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
EX="$HERE/../../exercises"
STACK="$EX/stack"
[ -f "$STACK/.env" ] || cp "$STACK/.env.example" "$STACK/.env"
base()   { docker compose -f "$STACK/compose.yaml" "$@"; }
health() { docker compose -f "$STACK/compose.yaml" -f "$HERE/compose.health.yaml" "$@"; }
ts() { date +%s.%N; }
since() { awk -v a="$1" -v b="$(ts)" 'BEGIN { printf "%.1f", b - a }'; }

echo "== A. running is not serving (base stack, no healthcheck) =="
base down -v >/dev/null 2>&1 || true
base up -d --wait >/dev/null 2>&1
base kill -s SIGUSR2 api >/dev/null 2>&1
echo "  GET / through the proxy, 5 s timeout: $(curl -s -m 5 -o /dev/null -w '%{http_code} after %{time_total}s' http://127.0.0.1:18700/ || true)"
echo "  docker compose ps: $(base ps --format '{{.Service}}={{.Status}}' api)"
echo "  State.Status:      $(docker inspect -f '{{.State.Status}}, restarts={{.RestartCount}}' "$(base ps -q api)")"

echo
echo "== B1. detect it: healthcheck added =="
health up -d --wait --force-recreate >/dev/null 2>&1
API=$(health ps -q api)
docker inspect -f '  healthcheck: {{json .Config.Healthcheck.Test}} interval={{.Config.Healthcheck.Interval}} timeout={{.Config.Healthcheck.Timeout}} retries={{.Config.Healthcheck.Retries}}' "$API"
"$EX/03-health/watch.sh" "$API" 40 | sed 's/^/  /' &
watch_pid=$!
sleep 2
health kill -s SIGUSR2 api >/dev/null 2>&1
echo "     2.0s  >>> SIGUSR2 sent: API wedged"
wait "$watch_pid"
echo "  last health log entry: $(docker inspect -f '{{range .State.Health.Log}}{{.ExitCode}} {{.Output}}|{{end}}' "$API" | tr -d '\n' | awk -F'|' '{ print $(NF-1) }' | cut -c1-90)"

echo
echo "== B2. liveness versus readiness during a database outage =="
health up -d --wait --force-recreate api >/dev/null 2>&1
API=$(health ps -q api)
health stop db >/dev/null 2>&1
t0=$(ts)
for i in 1 2 3 4; do
  sleep 5
  echo "  +$(since "$t0")s db stopped: api health=$(docker inspect -f '{{.State.Health.Status}}' "$API"), GET /ready -> $(curl -s -m 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:18700/ready), GET /health -> $(curl -s -m 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:18700/health)"
done
health start db >/dev/null 2>&1
sleep 4
echo "  db started again:     api health=$(docker inspect -f '{{.State.Health.Status}}' "$API"), GET /ready -> $(curl -s -m 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:18700/ready), restarts=$(docker inspect -f '{{.RestartCount}}' "$API")"

echo
echo "== C1. crash loop back-off: exit 3 immediately, --restart on-failure:6 =="
docker rm -f w7-crash >/dev/null 2>&1 || true
# BusyBox date has no sub-second format, so the start times come from `docker logs -t`, which stamps
# every line with the time the daemon received it.
to_seconds() { awk '{ split($1, t, "T"); split(t[2], h, ":"); sub("Z", "", h[3]); print h[1] * 3600 + h[2] * 60 + h[3] }'; }
docker run -d --name w7-crash --restart on-failure:6 alpine:3.22 sh -c 'echo started; exit 3' >/dev/null
while [ "$(docker inspect -f '{{.State.Restarting}}{{.State.Running}}' w7-crash)" != "falsefalse" ] || [ "$(docker inspect -f '{{.RestartCount}}' w7-crash)" -lt 6 ]; do sleep 1; done
docker logs -t w7-crash | to_seconds | awk 'NR == 1 { first = $1 } { printf "  start %d at +%6.2fs", NR, $1 - first; if (NR > 1) printf "   (waited %.2fs)", $1 - prev; print ""; prev = $1 }'
docker inspect -f '  final: status={{.State.Status}} exit={{.State.ExitCode}} restarts={{.RestartCount}}' w7-crash
docker rm -f w7-crash >/dev/null

echo
echo "== C2. a process that crashes after 12 s of running, --restart always, observed for 75 s =="
docker run -d --name w7-crash --restart always alpine:3.22 sh -c 'echo started; sleep 12; exit 3' >/dev/null
sleep 75
docker logs -t w7-crash | to_seconds | awk 'NR == 1 { first = $1 } { printf "  start %d at +%6.2fs", NR, $1 - first; if (NR > 1) printf "   (%.2fs of back-off after the crash)", $1 - prev - 12; print ""; prev = $1 }'
docker inspect -f '  restart count after 75 s: {{.RestartCount}}' w7-crash
docker rm -f w7-crash >/dev/null

echo
echo "== D. stopping the API with 20 requests in flight =="
for variant in "graceful (exec form, node is PID 1):compose.health.yaml" \
               "sh -c wrapper:compose.health.yaml compose.wrapper.yaml" \
               "sh -c wrapper + init=true:compose.health.yaml compose.wrapper.yaml compose.wrapper-init.yaml" \
               "sh -c wrapper + stop_grace_period 2s:compose.health.yaml compose.wrapper.yaml compose.short-grace.yaml"; do
  label=${variant%%:*}
  files=()
  for f in ${variant#*:}; do files+=("$HERE/$f"); done
  echo "-- $label"
  docker compose -f "$STACK/compose.yaml" $(printf -- '-f %s ' "${files[@]}") up -d --wait --force-recreate api >/dev/null 2>&1
  echo "   processes: $(docker exec "$(docker compose -f "$STACK/compose.yaml" ps -q api)" ps -o pid,comm | tail -n +2 | awk '{ printf "%s=%s ", $1, $2 }')"
  "$EX/03-health/shutdown-under-load.sh" "${files[@]}" | grep -v '^api command' | sed 's/^/   /'
done
health up -d --wait --force-recreate >/dev/null 2>&1
