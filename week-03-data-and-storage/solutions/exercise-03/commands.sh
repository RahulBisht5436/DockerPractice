#!/usr/bin/env bash
# Exercise 3 - bind mounts for development, live reload, and the I/O benchmark
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting container paths
docker rm -f -v w3dev >/dev/null 2>&1 || true
host_path() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }   # C:/... under Git Bash
P="${P:-3330}"              # host port; override if it is taken: P=4000 ./commands.sh

EXERCISES="$(host_path "$(dirname "$0")/../../exercises")"
rm -rf /tmp/w3dev /tmp/w3bench && mkdir -p /tmp/w3dev /tmp/w3bench
DEV="$(host_path /tmp/w3dev)"
BENCH_DIR="$(host_path /tmp/w3bench)"

# --- Part A: the bind mount hides the image's node_modules ---
cp "$EXERCISES"/app/{server.js,package.json,package-lock.json} "$DEV"/
docker run --rm -v "$DEV:/app" week03-notes:1.0 node server.js 2>&1 | grep -E "Cannot find|code:" || true
#   Error: Cannot find module 'pino'
#   code: 'MODULE_NOT_FOUND'

# Fix: an anonymous volume at /app/node_modules. It is empty, so copy-up fills it
# from the image's /app/node_modules, and it sits "in front of" the bind mount at that path.
docker run -d --name w3dev -p "$P:3000" -e DATA_DIR=/tmp \
  -v "$DEV:/app" -v /app/node_modules \
  week03-notes:1.0 node --watch server.js >/dev/null
sleep 3

# --- Part B: do host edits trigger a reload? ---
sed -i "s/status: 'ok'/status: 'ok-edited'/" "$DEV/server.js"
sleep 10
curl -s "127.0.0.1:$P/health"; echo
#   Linux host, or project inside WSL 2:   {"status":"ok-edited"}   (reloaded)
#   Windows path via Docker Desktop:       {"status":"ok"}          (no event, no reload)
docker exec w3dev grep -c ok-edited /app/server.js      # 1: the CONTENT did arrive

docker exec w3dev sed -i 's/ok-edited/ok-edited-2/' /app/server.js
sleep 3
curl -s "127.0.0.1:$P/health"; echo                      # {"status":"ok-edited-2"}: in-VM edits fire inotify
docker rm -f -v w3dev >/dev/null                         # -v also removes the node_modules anonymous volume

# --- Part C: benchmark, three runs per target ---
docker volume create --label course=docker-practice w3bench >/dev/null
for run in 1 2 3; do
  echo "run $run"
  docker run --rm -v "$EXERCISES/bench:/bench:ro" alpine:3.22 sh -c "mkdir -p /layer && sh /bench/io-bench.sh /layer"
  docker run --rm -v "$EXERCISES/bench:/bench:ro" -v w3bench:/volume alpine:3.22 sh /bench/io-bench.sh /volume
  docker run --rm -v "$EXERCISES/bench:/bench:ro" -v "$BENCH_DIR:/bind" alpine:3.22 sh /bench/io-bench.sh /bind
done

# npm ci: node_modules on a named volume versus on the bind mount
cp "$EXERCISES"/app/package*.json "$BENCH_DIR"/
docker volume create --label course=docker-practice w3nm >/dev/null
time docker run --rm -v "$BENCH_DIR:/src:ro" -v w3nm:/work -w /work node:24-alpine \
  sh -c "cp /src/package*.json . && npm ci --no-audit --no-fund >/dev/null"
time docker run --rm -v "$BENCH_DIR:/work" -w /work node:24-alpine \
  sh -c "npm ci --no-audit --no-fund >/dev/null"

docker volume rm w3bench w3nm >/dev/null
