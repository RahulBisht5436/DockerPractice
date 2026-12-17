#!/usr/bin/env bash
# Exercise 2: measure what the API and worker actually use, idle and under load, so that limits are
# set from evidence rather than guessed.
#
#   ./measure-usage.sh [seconds-per-level] [extra compose files...]
#
# For each load level it runs the load generator against the API from inside the stack's network,
# samples `docker stats` once a second, and reports peak memory, peak CPU, and the load result.
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
SECONDS_PER_LEVEL="${1:-15}"
shift || true
FILES=(-f "$HERE/../stack/compose.yaml")
for extra in "$@"; do FILES+=(-f "$extra"); done
dc() { docker compose "${FILES[@]}" "$@"; }

API=$(dc ps -q api | head -1)
WORKER=$(dc ps -q worker | head -1)
[ -n "$API" ] && [ -n "$WORKER" ] || { echo "start the stack first: docker compose ${FILES[*]} up -d --wait" >&2; exit 1; }

sample() {   # sample SECONDS -> "peak_api_mib peak_api_cpu peak_worker_mib peak_worker_cpu"
  local end=$((SECONDS + $1)) pam=0 pac=0 pwm=0 pwc=0
  while [ $SECONDS -lt $end ]; do
    while read -r id mem cpu; do
      mem_mib=$(awk -v m="$mem" 'BEGIN { v = m + 0; if (m ~ /GiB/) v *= 1024; else if (m ~ /KiB/) v /= 1024; else if (m ~ /kB/) v /= 1000; printf "%.1f", v }')
      cpu=${cpu%\%}
      if [ "$id" = "${API:0:12}" ]; then
        pam=$(awk -v a="$pam" -v b="$mem_mib" 'BEGIN { print (b > a) ? b : a }'); pac=$(awk -v a="$pac" -v b="$cpu" 'BEGIN { print (b > a) ? b : a }')
      else
        pwm=$(awk -v a="$pwm" -v b="$mem_mib" 'BEGIN { print (b > a) ? b : a }'); pwc=$(awk -v a="$pwc" -v b="$cpu" 'BEGIN { print (b > a) ? b : a }')
      fi
    done < <(docker stats --no-stream --format '{{.ID}} {{.MemUsage}} {{.CPUPerc}}' "$API" "$WORKER" | awk '{ print $1, $2, $NF }')
  done
  echo "$pam $pac $pwm $pwc"
}

printf '%-28s %10s %9s %12s %11s %8s %8s %8s\n' level api-MiB api-CPU% worker-MiB worker-CPU% rps p99-ms errors
printf '%-28s %10s %9s %12s %11s\n' "idle" $(sample 5)

run_level() {   # run_level LABEL CONCURRENCY URL [BODY]
  local label=$1 conc=$2 url=$3 body=${4:-} out stats
  local args=(--url "$url" --concurrency "$conc" --duration "$SECONDS_PER_LEVEL")
  [ -n "$body" ] && args+=(--method POST --body "$body")
  out=$(mktemp)
  dc run --rm --no-deps -T load "${args[@]}" > "$out" 2>/dev/null &
  local pid=$!
  stats=$(sample "$SECONDS_PER_LEVEL")
  wait "$pid"
  local rps p99 errs
  rps=$(sed -E 's/.*"rps":([0-9.]+).*/\1/' "$out")
  p99=$(sed -E 's/.*"p99":([0-9.null]+).*/\1/' "$out")
  errs=$(sed -E 's/.*"errors":\{([^}]*)\}.*/\1/' "$out"); errs=${errs:-none}
  printf '%-28s %10s %9s %12s %11s %8s %8s %8s\n' "$label" $stats "$rps" "$p99" "$errs"
  rm -f "$out"
}

run_level "GET / c=10"           10 http://api:3000/
run_level "GET / c=50"           50 http://api:3000/
run_level "GET /jobs c=20"       20 "http://api:3000/jobs?limit=100"
run_level "POST /jobs c=20"      20 http://api:3000/jobs '{"text":"load test job"}'
