#!/usr/bin/env bash
# Exercise 2 - limits: measure, size, break on purpose, read the evidence, and rotate the logs.
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
EX="$HERE/../../exercises"
STACK="$EX/stack"
HARD="$HERE/../exercise-01/compose.hardened.yaml"
LIM="$HERE/compose.limits.yaml"
[ -f "$STACK/.env" ] || cp "$STACK/.env.example" "$STACK/.env"
dc() { docker compose -f "$STACK/compose.yaml" -f "$HARD" "$@"; }
dcl() { docker compose -f "$STACK/compose.yaml" -f "$HARD" -f "$LIM" "$@"; }

echo "== A. measured usage, hardened stack, no limits =="
dc down -v >/dev/null 2>&1 || true
dc up -d --wait >/dev/null 2>&1
"$EX/02-limits/measure-usage.sh" 10 "$HARD"
echo "  other services, after the load:"
docker stats --no-stream --format '    {{.Name}}: {{.MemUsage}}, {{.PIDs}} processes' $(dc ps -q db redis proxy)

echo
echo "== B. four ways to run out of memory =="
"$EX/02-limits/oom-lab.sh"

echo
echo "== C. Node's default heap ceiling versus the container limit =="
for m in 64m 128m 256m 512m 1g 2g; do
  docker run --rm --memory "$m" week07-jobs:1.0 node -e \
    "const v8=require('v8'); console.log('  limit $m'.padEnd(14), '-> V8 heap ceiling', Math.round(v8.getHeapStatistics().heap_size_limit/1048576), 'MB')"
done

echo
echo "== D. an OOM kill of a process that is not PID 1 =="
dc exec -T api node src/memhog.js buffer 16 >/dev/null 2>&1 &
sleep 1
docker update --memory 128m --memory-swap 128m "$(dc ps -q api)" >/dev/null
wait $! && echo "  memhog exited 0" || echo "  memhog (inside the api container) exited with $?"
docker inspect -f '  api container: status={{.State.Status}} OOMKilled={{.State.OOMKilled}} restarts={{.RestartCount}}' "$(dc ps -q api)"
echo "  API still serving: $(curl -s -m 3 http://127.0.0.1:18700/health)"
echo "  kernel's record:   $(docker exec "$(dc ps -q api)" cat /sys/fs/cgroup/memory.events | tr '\n' ' ')"

echo
echo "== E. PID limit =="
echo "  --pids-limit 32: $(docker run --rm --pids-limit 32 week07-jobs:1.0 node src/spawn-many.js 100)"
echo "  no limit:        $(docker run --rm week07-jobs:1.0 node src/spawn-many.js 100)"

echo
echo "== F. log retention =="
"$EX/02-limits/log-flood.sh"

echo
echo "== G. the limits override applied =="
# A fresh volume, so that the comparison with part A starts from the same empty jobs table.
dcl down -v >/dev/null 2>&1
dcl up -d --wait >/dev/null 2>&1
for svc in proxy api worker db redis; do
  docker inspect -f "  $svc: memory={{.HostConfig.Memory}} swap={{.HostConfig.MemorySwap}} nanocpus={{.HostConfig.NanoCpus}} pids={{.HostConfig.PidsLimit}} log={{.HostConfig.LogConfig.Type}} {{.HostConfig.LogConfig.Config}}" "$(dcl ps -q "$svc")"
done
echo "  api heap ceiling: $(dcl exec -T api node -e "console.log(Math.round(require('v8').getHeapStatistics().heap_size_limit/1048576)+' MB')")"
echo "  redis maxmemory:  $(dcl exec -T redis redis-cli config get maxmemory | tail -1) bytes, policy $(dcl exec -T redis redis-cli config get maxmemory-policy | tail -1)"
echo "  proxy processes:  $(docker stats --no-stream --format '{{.PIDs}}' "$(dcl ps -q proxy)") (worker_processes pinned, not auto)"
echo "  measured again, with limits:"
"$EX/02-limits/measure-usage.sh" 10 "$HARD" "$LIM"

echo
echo "== H. does a CPU limit cost throughput? =="
echo "  as sized (api cpus=2.0, db cpus=2.0):"
"$EX/02-limits/throttle-check.sh" "http://api:3000/jobs?limit=100" "$HARD" "$LIM" | sed 's/^/  /'
# `docker update` changes the limit on a running container, so the comparison is on the same data in
# the same table: the only variable is the quota.
docker update --cpus 1 "$(dcl ps -q api)" >/dev/null
docker update --cpus 1 "$(dcl ps -q db)" >/dev/null
echo "  both lowered to cpus=1.0 with docker update, same data:"
"$EX/02-limits/throttle-check.sh" "http://api:3000/jobs?limit=100" "$HARD" "$LIM" | sed 's/^/  /'
echo "  jobs in the table: $(dcl exec -T db psql -U jobs -d jobs -tAc 'SELECT count(*) FROM jobs')"

echo
echo "== I. is the GET / drop between A and G a real cost of the limits? =="
# Parts A and G differ by about 25 % on GET /, which is the kind of number that starts a week of
# tuning. Before believing it, change one thing at a time on a stack that is already running.
NOCAP="$HERE/compose.no-heap-cap.yaml"
docker update --cpus 2 "$(dcl ps -q api)" >/dev/null   # undo part H
docker update --cpus 2 "$(dcl ps -q db)" >/dev/null
echo "  1. the sized quota (cpus=2.0):"
"$EX/02-limits/throttle-check.sh" "http://api:3000/" "$HARD" "$LIM" | sed 's/^/    /'
echo "  2. the same container with the quota removed (docker update --cpus 0):"
docker update --cpus 0 "$(dcl ps -q api)" >/dev/null
"$EX/02-limits/throttle-check.sh" "http://api:3000/" "$HARD" "$LIM" | sed 's/^/    /'
echo "  3. the quota put back, to show the spread between identical runs:"
docker update --cpus 2 "$(dcl ps -q api)" >/dev/null
"$EX/02-limits/throttle-check.sh" "http://api:3000/" "$HARD" "$LIM" | sed 's/^/    /'
echo "  4. the other new variable, the 64 MB heap ceiling, removed:"
docker compose -f "$STACK/compose.yaml" -f "$HARD" -f "$LIM" -f "$NOCAP" up -d --wait --force-recreate api >/dev/null 2>&1
"$EX/02-limits/throttle-check.sh" "http://api:3000/" "$HARD" "$LIM" "$NOCAP" | sed 's/^/    /'
dcl up -d --wait --force-recreate api >/dev/null 2>&1
