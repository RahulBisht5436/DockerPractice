#!/usr/bin/env bash
# Exercise 5 - backup and restore. Needs notes-data (exercise 1) and pgdata (exercise 2).
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting container paths
docker rm -f w3r w3x pg pg2 >/dev/null 2>&1 || true; docker volume rm notes-restored w3root pgrestore >/dev/null 2>&1 || true
DEVNULL=/dev/null; [ -n "${MSYSTEM:-}" ] && DEVNULL=NUL   # native curl.exe cannot open /dev/null
cd "$(dirname "$0")"

wait_pg() { for _ in $(seq 1 30); do docker exec "$1" pg_isready -U postgres -q 2>/dev/null && sleep 1 && return; sleep 1; done; }
wait_up() { for _ in $(seq 1 20); do curl -s "127.0.0.1:$1/info" >/dev/null 2>&1 && return; sleep 0.5; done; }
count() { curl -s "127.0.0.1:$1/notes" | sed -E 's/.*"count":([0-9]+).*/\1/'; }

host_path() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }   # C:/... under Git Bash

rm -rf /tmp/w3backups && mkdir -p /tmp/w3backups
BACKUPS="$(host_path /tmp/w3backups)"

# --- Part A: volume backup and restore ---
ARCHIVE=$(./backup-volume.sh notes-data "$BACKUPS")
echo "backup: $ARCHIVE"
docker run --rm -v "$BACKUPS:/backup:ro" alpine:3.22 \
  tar tzvf "/backup/$(basename "$ARCHIVE")"
#   drwxr-xr-x 1000/1000   0 ./
#   -rw-r--r-- 1000/1000 377 ./notes.jsonl        <- numeric owners preserved

./restore-volume.sh "$ARCHIVE" notes-restored
docker run -d --name w3r -p 3340:3000 -v notes-restored:/data week03-notes:1.0 >/dev/null; wait_up 3340
echo "restored count: $(count 3340)"
curl -s -o "$DEVNULL" -w 'append after restore: HTTP %{http_code}\n' -X POST 127.0.0.1:3340/notes \
  -H 'content-type: application/json' -d '{"text":"after restore"}'          # 201: the real test
echo "count after append: $(count 3340)"
docker rm -f w3r >/dev/null

# --- Part B: logical Postgres backup with pg_dump, restored into a fresh database ---
docker run -d --name pg -e POSTGRES_PASSWORD=first-pass -v pgdata:/var/lib/postgresql/data postgres:16-alpine >/dev/null; wait_pg pg
docker exec pg pg_dump -U postgres -Fc -f /tmp/app.dump postgres
docker cp pg:/tmp/app.dump "$BACKUPS/app.dump" >/dev/null
ls -l "$BACKUPS/app.dump"                                            # 1446 bytes in the captured run

docker volume create --label course=docker-practice pgrestore >/dev/null
docker run -d --name pg2 -e POSTGRES_PASSWORD=x -v pgrestore:/var/lib/postgresql/data postgres:16-alpine >/dev/null; wait_pg pg2
docker cp "$BACKUPS/app.dump" pg2:/tmp/app.dump >/dev/null
docker exec pg2 pg_restore -U postgres -d postgres /tmp/app.dump
echo "restored rows: $(docker exec pg2 psql -U postgres -tAc 'SELECT count(*) FROM orders')"   # 3
docker rm -f pg pg2 >/dev/null
docker volume rm pgrestore >/dev/null

# The Windows PowerShell 5.1 trap (run in PowerShell, not here):
#   docker exec pg pg_dump -U postgres -Fc postgres > app-redirect.dump   # 2942 bytes, UTF-16 mangled
#   pg_restore: error: input file does not appear to be a valid archive

# --- Part C: one run as root leaves root-owned files behind ---
docker volume create --label course=docker-practice w3root >/dev/null
docker run -d --name w3x -p 3341:3000 --user root -v w3root:/data week03-notes:1.0 >/dev/null; wait_up 3341
curl -s -o "$DEVNULL" -X POST 127.0.0.1:3341/notes -H 'content-type: application/json' -d '{"text":"written as root"}'
docker rm -f w3x >/dev/null

docker run -d --name w3x -p 3341:3000 -v w3root:/data week03-notes:1.0 >/dev/null; wait_up 3341
curl -s 127.0.0.1:3341/health; echo                                  # {"status":"ok"}  <- misleading
curl -s -w ' HTTP %{http_code}\n' -X POST 127.0.0.1:3341/notes -H 'content-type: application/json' -d '{"text":"as node"}'
#   {"error":"EACCES: permission denied, open '/data/notes.jsonl'","code":"EACCES"} HTTP 500
docker exec w3x ls -ln /data                                         # notes.jsonl owned by 0:0
docker rm -f w3x >/dev/null

docker run --rm -v w3root:/data alpine:3.22 chown -R 1000:1000 /data # the fix
docker run -d --name w3x -p 3341:3000 -v w3root:/data week03-notes:1.0 >/dev/null; wait_up 3341
curl -s -o "$DEVNULL" -w 'after chown: HTTP %{http_code}\n' -X POST 127.0.0.1:3341/notes \
  -H 'content-type: application/json' -d '{"text":"as node"}'                   # 201
docker rm -f w3x >/dev/null
docker volume rm w3root notes-restored >/dev/null
