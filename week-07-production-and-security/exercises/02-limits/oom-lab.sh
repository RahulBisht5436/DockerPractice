#!/usr/bin/env bash
# Exercise 2 part B: make a container run out of memory four different ways, and read the evidence.
#   ./oom-lab.sh
# Each case runs src/memhog.js under a memory limit and prints how the process ended: the exit code,
# Docker's OOMKilled flag, the last usage line the process printed, and how long it survived.
set -uo pipefail
export MSYS_NO_PATHCONV=1
IMAGE=week07-jobs:1.0

run_case() {   # run_case "label" docker-run-flags... -- memhog-args...
  local label=$1; shift
  local flags=() name=w7-oom-$RANDOM
  while [ "$1" != "--" ]; do flags+=("$1"); shift; done; shift
  local t0 t1 out
  t0=$(date +%s.%N)
  out=$(docker run --name "$name" "${flags[@]}" "$IMAGE" node "$@" 2>&1)
  t1=$(date +%s.%N)
  echo "== $label"
  echo "   flags:     ${flags[*]}"
  echo "   first:     $(echo "$out" | head -1)"
  echo "   last line: $(echo "$out" | grep -E '^step=' | tail -1)"
  echo "   stderr:    $(echo "$out" | grep -E 'heap out of memory|FATAL' | head -1 | cut -c1-90)"
  echo "   result:    $(docker inspect -f 'exit={{.State.ExitCode}} OOMKilled={{.State.OOMKilled}}' "$name"), survived $(awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.1f s", b - a }')"
  docker rm "$name" >/dev/null
}

run_case "1. Buffers (off-heap), --memory 128m"                   --memory 128m -- src/memhog.js buffer 16
run_case "2. Buffers (off-heap), --memory 128m --memory-swap 128m" --memory 128m --memory-swap 128m -- src/memhog.js buffer 16
run_case "3. JS heap, --memory 128m --memory-swap 128m"           --memory 128m --memory-swap 128m -- src/memhog.js heap 8
run_case "4. JS heap, --max-old-space-size=64 under the same limit" --memory 128m --memory-swap 128m -- --max-old-space-size=64 src/memhog.js heap 8
