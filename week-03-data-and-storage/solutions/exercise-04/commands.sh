#!/usr/bin/env bash
# Exercise 4 - permissions: EACCES, EROFS, and tmpfs
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting container paths
P="${P:-3320}"              # host port; override if it is taken: P=4000 ./commands.sh
docker rm -f w3p >/dev/null 2>&1 || true; docker volume rm w3perm >/dev/null 2>&1 || true

info() { curl -s "127.0.0.1:$P/info" | grep -oE '"(uid|dataDir|dataDirWritable|dataDirError)":[^,]*' | paste -sd' '; }

# 1. Reproduce: a volume at a path the image did not prepare
docker volume create --label course=docker-practice w3perm >/dev/null
docker run -d --name w3p -p "$P:3000" -e DATA_DIR=/srv/notes -v w3perm:/srv/notes week03-notes:1.0 >/dev/null; sleep 2
docker logs w3p 2>&1 | head -n 1
#   ... "code":"EACCES","reason":"EACCES: permission denied, open '/srv/notes/.write-probe-...'" ... DATA DIRECTORY IS NOT WRITABLE
curl -s -w ' HTTP %{http_code}\n' "127.0.0.1:$P/health"                  # 503

# 2. The two facts
docker exec w3p id                     # uid=1000(node) gid=1000(node)
docker exec w3p ls -ldn /srv/notes     # drwxr-xr-x 2 0 0 ... /srv/notes   <- root-owned, 0755
docker rm -f w3p >/dev/null

# 3a. Mount at the path the image prepared (copy-up carries node:node ownership)
docker run -d --name w3p -p "$P:3000" -v w3perm:/data week03-notes:1.0 >/dev/null; sleep 2
info; docker rm -f w3p >/dev/null       # uid 1000, writable true
# The volume was still empty (the failed run wrote nothing), so copy-up also re-owned its root to 1000.
# A volume that already held root-owned files would NOT be fixed this way; that needs 3b.
docker volume rm w3perm >/dev/null && docker volume create --label course=docker-practice w3perm >/dev/null

# 3b. One-off chown with a throwaway root container
docker run --rm -v w3perm:/srv/notes alpine:3.22 chown 1000:1000 /srv/notes
docker run -d --name w3p -p "$P:3000" -e DATA_DIR=/srv/notes -v w3perm:/srv/notes week03-notes:1.0 >/dev/null; sleep 2
info; docker rm -f w3p >/dev/null       # uid 1000, writable true
docker volume rm w3perm >/dev/null && docker volume create --label course=docker-practice w3perm >/dev/null

# 3c. --user root (works; ranked last but one)
docker run -d --name w3p -p "$P:3000" --user root -e DATA_DIR=/srv/notes -v w3perm:/srv/notes week03-notes:1.0 >/dev/null; sleep 2
info; docker rm -f w3p >/dev/null       # uid 0, writable true
docker volume rm w3perm >/dev/null

# 5. EROFS twice: a read-only mount, and a read-only root filesystem
docker volume create --label course=docker-practice notes-data >/dev/null   # no-op if it exists
docker run -d --name w3p -p "$P:3000" -v notes-data:/data:ro week03-notes:1.0 >/dev/null; sleep 2
info; docker rm -f w3p >/dev/null       # writable false, EROFS
docker run -d --name w3p -p "$P:3000" --read-only week03-notes:1.0 >/dev/null; sleep 2
info; docker rm -f w3p >/dev/null       # writable false, EROFS

# 6. Read-only root filesystem + a private, size-limited tmpfs for the data dir
docker run -d --name w3p -p "$P:3000" --read-only \
  --tmpfs /data:rw,size=16m,uid=1000,gid=1000,mode=0700 week03-notes:1.0 >/dev/null; sleep 2
info                                    # writable true
docker exec w3p sh -c 'ls -ldn /data; df -h /data | tail -n 1'
#   drwx------ 2 1000 1000 40 ... /data
#   tmpfs 16.0M 0 16.0M 0% /data
docker rm -f w3p >/dev/null
docker run --rm --tmpfs /scratch alpine:3.22 ls -ldn /scratch
#   drwxrwxrwt 2 0 0 40 ... /scratch     <- the default: world-writable, sticky
