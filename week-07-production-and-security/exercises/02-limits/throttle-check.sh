#!/usr/bin/env bash
# Exercise 2 part E: which container's CPU limit is costing throughput? Runs one load level and reports,
# for each service, how often the kernel throttled it (cpu.stat) while the load ran.
#   ./throttle-check.sh URL [extra compose files...]
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
URL="${1:-http://api:3000/jobs?limit=100}"
shift || true
FILES=(-f "$HERE/../stack/compose.yaml")
for extra in "$@"; do FILES+=(-f "$extra"); done
dc() { docker compose "${FILES[@]}" "$@"; }

stat_of() { docker exec "$(dc ps -q "$1")" cat /sys/fs/cgroup/cpu.stat | awk '/^(nr_periods|nr_throttled|throttled_usec)/ { printf "%s ", $2 }'; }
declare -A before
for svc in api db; do before[$svc]=$(stat_of "$svc"); done
result=$(dc run --rm --no-deps -T load --url "$URL" --concurrency 20 --duration 10 2>/dev/null)
echo "load: $(echo "$result" | sed -E 's/.*"rps":([0-9.]+).*"p99":([0-9.]+).*/rps=\1 p99=\2 ms/')"
for svc in api db; do
  read -r p0 t0 u0 <<< "${before[$svc]}"
  read -r p1 t1 u1 <<< "$(stat_of "$svc")"
  periods=$((p1 - p0)); throttled=$((t1 - t0))
  printf '  %-4s throttled in %5d of %5d periods (%3d%%), %6.1f s of throttling\n' "$svc" "$throttled" "$periods" \
    "$(( periods > 0 ? 100 * throttled / periods : 0 ))" "$(awk -v a="$u0" -v b="$u1" 'BEGIN { print (b - a) / 1e6 }')"
done
