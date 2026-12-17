#!/usr/bin/env bash
# The pipeline's test gate: start the real stack with a candidate image and assert its behaviour.
#
#   ./smoke-test.sh week08-jobs:ci
#   ./smoke-test.sh ghcr.io/you/jobs@sha256:abc...
#
# This is an integration test, not a unit test, and the distinction is the point. A unit test tells
# you the source was correct. This tells you the artifact is: the right code, the right
# dependencies, the right user, the right entrypoint, and a worker that actually drains the queue.
# A pipeline that tests the source and ships the image has tested the wrong thing.
#
# Exit 0 means the image is publishable. Any failure exits non-zero and prints what it saw.
set -uo pipefail

IMAGE="${1:?usage: smoke-test.sh IMAGE}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="${TEST_PORT:-18800}"
BASE="http://127.0.0.1:$PORT"
export TEST_IMAGE="$IMAGE" TEST_PORT="$PORT"

compose() { docker compose -f "$HERE/compose.test.yaml" "$@"; }
cleanup() { compose down -v --remove-orphans >/dev/null 2>&1; }
trap cleanup EXIT

pass=0 fail=0
check() {   # check "name" "expected" "actual"
  if [ "$2" = "$3" ]; then
    printf '  ok    %-46s %s\n' "$1" "$3"; pass=$((pass + 1))
  else
    printf '  FAIL  %-46s expected %s, got %s\n' "$1" "$2" "$3"; fail=$((fail + 1))
  fi
}
status() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$1"; }
body()   { curl -s --max-time 5 "$@"; }

echo "== smoke test: $IMAGE =="
cleanup
if ! compose up -d --wait --wait-timeout 120 >/tmp/w8-up.log 2>&1; then
  echo "  FAIL  the stack did not become healthy"
  tail -20 /tmp/w8-up.log | sed 's/^/        /'
  compose ps --format '        {{.Service}} {{.Status}}'
  compose logs --tail 20 api | sed 's/^/        /'
  exit 1
fi

# --- the service answers -----------------------------------------------------------------------
check "GET /health"            200 "$(status "$BASE/health")"
check "GET /ready"             200 "$(status "$BASE/ready")"
check "GET /ready says postgres is ok" ok \
  "$(body "$BASE/ready" | sed -n 's/.*"postgres":"\([a-z]*\)".*/\1/p')"
check "GET /ready says redis is ok"    ok \
  "$(body "$BASE/ready" | sed -n 's/.*"redis":"\([a-z]*\)".*/\1/p')"

# --- the whole path works, not just the API ------------------------------------------------------
# Posting a job and waiting for the worker to finish it exercises the API, Postgres, Redis and the
# worker in one assertion. If any of them is the wrong version, this is what catches it.
job_id=$(body -X POST -H 'content-type: application/json' \
  -d '{"text":"smoke test"}' "$BASE/jobs" | sed -n 's/.*"id":"\?\([0-9]*\)"\?.*/\1/p')
check "POST /jobs returns an id"  yes "$([ -n "$job_id" ] && echo yes || echo no)"

final=timeout
for _ in $(seq 1 30); do
  s=$(body "$BASE/jobs/$job_id" | sed -n 's/.*"status":"\([a-z]*\)".*/\1/p')
  if [ "$s" = "done" ] || [ "$s" = "failed" ]; then final="$s"; break; fi
  sleep 0.5
done
check "the worker processed the job" done "$final"

# --- the artifact is the one we think it is -------------------------------------------------------
# These are supply-chain assertions, not functional ones. They fail when someone "temporarily"
# reverts a hardening decision, which is exactly when nobody is looking.
check "the API does not run as root" yes \
  "$(compose exec -T api id -u | tr -d '\r' | awk '{ print ($1 != 0) ? "yes" : "no" }')"
check "no package manager in the image" yes \
  "$(compose exec -T api sh -c 'command -v npm >/dev/null 2>&1 && echo no || echo yes' | tr -d '\r')"
# `/proc/1/cmdline`, not `/proc/1/comm`: Node renames its main thread, so `comm` reads `MainThread`
# and an assertion against it would pass for a shell-wrapped entrypoint too.
check "PID 1 is node, not a shell" node \
  "$(compose exec -T api sh -c 'tr "\0" "\n" < /proc/1/cmdline | head -1 | xargs basename' | tr -d '\r')"

echo "  ---"
echo "  $pass passed, $fail failed"
[ "$fail" -eq 0 ]
