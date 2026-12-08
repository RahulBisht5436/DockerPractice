#!/usr/bin/env bash
# Times "save a file" -> "the API serves the change", for one development-loop mode.
#   ./measure-reload.sh rebuild [runs]                       docker compose up --build after each edit
#   ./measure-reload.sh bind    [runs] compose.bind.yaml     your bind-mount override file
#   ./measure-reload.sh watch   [runs] compose.watch.yaml    your develop.watch override file
# Edits go to workdir/src/message.js, a scratch copy of ../app; the starter is never modified.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"

MODE="${1:?usage: $0 rebuild|bind|watch [runs] [override-file]}"
RUNS="${2:-5}"
OVERRIDE="${3:-}"
URL="http://127.0.0.1:${API_PORT:-18540}/"
TIMEOUT_S="${TIMEOUT_S:-30}"

FILES=(-f compose.yaml)
if [ "$MODE" != rebuild ]; then
  [ -f "$OVERRIDE" ] || { echo "mode $MODE needs an override file as the third argument" >&2; exit 2; }
  FILES+=(-f "$OVERRIDE")
fi

now_ms() { date +%s%3N; }
message() { curl -s -m 1 "$URL" | sed -nE 's/.*"message":"([^"]*)".*/\1/p'; }
wait_for() { local want=$1 deadline=$(( $(now_ms) + TIMEOUT_S * 1000 )); while [ "$(now_ms)" -lt "$deadline" ]; do [ "$(message)" = "$want" ] && return 0; sleep 0.1; done; return 1; }

rm -rf workdir && mkdir workdir && cp -r ../app/. workdir/
docker compose "${FILES[@]}" down >/dev/null 2>&1 || true

WATCH_PID=""
cleanup() { [ -n "$WATCH_PID" ] && kill "$WATCH_PID" 2>/dev/null || true; docker compose "${FILES[@]}" down -v >/dev/null 2>&1 || true; }
trap cleanup EXIT

if [ "$MODE" = watch ]; then
  docker compose "${FILES[@]}" up --watch >"${TMPDIR:-/tmp}/w5-watch.log" 2>&1 &
  WATCH_PID=$!
else
  docker compose "${FILES[@]}" up -d --build --wait >/dev/null 2>&1
fi
wait_for "jobs api v1" || { echo "stack did not come up" >&2; exit 1; }
sleep 2

results=()
for i in $(seq 1 "$RUNS"); do
  want="edit $i $RANDOM"
  printf "'use strict';\nmodule.exports = { message: '%s' };\n" "$want" > workdir/src/message.js
  start=$(now_ms)
  [ "$MODE" = rebuild ] && docker compose "${FILES[@]}" up -d --build --wait api >/dev/null 2>&1
  if wait_for "$want"; then results+=("$(( $(now_ms) - start ))"); else results+=("timeout>${TIMEOUT_S}s"); fi
  sleep 1
done

echo "$MODE: ${results[*]} (ms)"
if [ "$MODE" = watch ]; then
  echo "synced file in the container: $(docker compose "${FILES[@]}" exec -T api ls -l src/message.js)"
fi
