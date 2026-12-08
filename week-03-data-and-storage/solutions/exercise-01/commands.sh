#!/usr/bin/env bash
# Exercise 1 - the writable layer is disposable; named volumes and copy-up
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting container paths like /data
DEVNULL=/dev/null; [ -n "${MSYSTEM:-}" ] && DEVNULL=NUL         # native curl.exe cannot open /dev/null
host_path() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }   # C:/... under Git Bash
P="${P:-3310}"              # host port; override if it is taken: P=4000 ./commands.sh
URL="http://127.0.0.1:$P"   # 127.0.0.1, not localhost: localhost may resolve to ::1 and reach another process

docker rm -f notes notes-bind >/dev/null 2>&1 || true
cd "$(dirname "$0")/../../exercises/app"

post() { curl -s -o "$DEVNULL" -X POST "$URL/notes" -H 'content-type: application/json' -d "{\"text\":\"$1\"}"; }
count() { curl -s "$URL/notes" | sed -E 's/.*"count":([0-9]+).*/\1/'; }
wait_up() { for _ in $(seq 1 20); do curl -sf "$URL/health" >"$DEVNULL" 2>&1 && return; sleep 0.5; done; }

docker build -q -t week03-notes:1.0 .

# 1-3. No mount: survives stop/start, not rm
docker run -d --name notes -p "$P:3000" week03-notes:1.0 >/dev/null; wait_up
post a; post b
echo "after 2 posts:        $(count)"          # 2
docker diff notes                               # C /data   A /data/notes.jsonl
docker stop notes >/dev/null && docker start notes >/dev/null; wait_up
echo "after stop/start:     $(count)"          # 2
docker rm -f notes >/dev/null
docker run -d --name notes -p "$P:3000" week03-notes:1.0 >/dev/null; wait_up
echo "after rm + run:       $(count)"          # 0
docker rm -f notes >/dev/null

# 4. Named volume
docker volume create --label course=docker-practice notes-data >/dev/null
docker run -d --name notes -p "$P:3000" -v notes-data:/data week03-notes:1.0 >/dev/null; wait_up
post one; post two; post three
docker rm -f notes >/dev/null
docker run -d --name notes -p "$P:3000" -v notes-data:/data week03-notes:1.0 >/dev/null; wait_up
echo "rm + run, volume:     $(count)"          # 3
docker rm -f notes >/dev/null

# 5. Inspect, and find the file you never wrote (copy-up from the image)
docker volume inspect notes-data
docker run --rm -v notes-data:/v:ro alpine:3.22 ls -ln /v
#   -rw-r--r-- 1 1000 1000  50 IMAGE_SEED.txt   <- copied from the image into the empty volume
#   -rw-r--r-- 1 1000 1000 377 notes.jsonl

# 6. Copy-up happens only into an EMPTY volume
docker run --rm -v notes-data:/v alpine:3.22 rm /v/IMAGE_SEED.txt
docker run --rm -v notes-data:/data week03-notes:1.0 ls /data   # notes.jsonl only - it does not come back

# 7. A bind mount hides the image's /data entirely
mkdir -p /tmp/w3bind
docker run -d --name notes-bind -p "$P:3000" -v "$(host_path /tmp/w3bind):/data" week03-notes:1.0 >/dev/null; wait_up
curl -s "$URL/info"; echo                       # "seedFilePresent":false
docker rm -f notes-bind >/dev/null

# notes-data is kept on purpose: exercise 5 backs it up.
