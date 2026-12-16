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
echo "  measured again, with limits:"
"$EX/02-limits/measure-usage.sh" 10 "$HARD" "$LIM"

echo
echo "== H. which limit cost the GET /jobs throughput? =="
echo "  db at cpus=1.0:"
"$EX/02-limits/throttle-check.sh" "http://api:3000/jobs?limit=100" "$HARD" "$LIM" | sed 's/^/  /'
docker update --cpus 2 "$(dcl ps -q db)" >/dev/null
echo "  db raised to cpus=2.0 with docker update, same data:"
"$EX/02-limits/throttle-check.sh" "http://api:3000/jobs?limit=100" "$HARD" "$LIM" | sed 's/^/  /'
echo "  jobs in the table: $(dcl exec -T db psql -U jobs -d jobs -tAc 'SELECT count(*) FROM jobs')"
