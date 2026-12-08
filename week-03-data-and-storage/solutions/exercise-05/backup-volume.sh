#!/usr/bin/env bash
# Back up a Docker volume to a timestamped .tgz with a SHA-256 checksum.
#
# Usage: ./backup-volume.sh VOLUME DEST_DIR
#
# The volume is mounted read-only, so the backup cannot modify the source.
# This is a FILE-level backup: stop anything writing to the volume first, or use the
# application's own dump tool (pg_dump, mysqldump) for databases.
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting /backup and /data into C:\ paths

VOLUME="${1:?usage: backup-volume.sh VOLUME DEST_DIR}"
DEST_DIR="${2:?usage: backup-volume.sh VOLUME DEST_DIR}"
IMAGE="alpine:3.22"

if ! docker volume inspect "$VOLUME" >/dev/null 2>&1; then
  echo "error: volume '$VOLUME' does not exist" >&2
  exit 1
fi

writers=$(docker ps -q --filter "volume=$VOLUME")
if [ -n "$writers" ]; then
  echo "warning: running containers use '$VOLUME': $(echo "$writers" | tr '\n' ' ')" >&2
  echo "warning: a file-level copy of data that is being written may be inconsistent" >&2
fi

# Absolute host path for a bind mount; `pwd -W` yields C:/... under Git Bash, plain `pwd` elsewhere.
host_path() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }

mkdir -p "$DEST_DIR"
DEST_ABS="$(host_path "$DEST_DIR")"
ARCHIVE="${VOLUME}-$(date -u +%Y%m%dT%H%M%SZ).tgz"

docker run --rm \
  -v "$VOLUME:/data:ro" \
  -v "$DEST_ABS:/backup" \
  "$IMAGE" sh -c "tar czf /backup/$ARCHIVE -C /data . && cd /backup && sha256sum $ARCHIVE > $ARCHIVE.sha256"

echo "$DEST_DIR/$ARCHIVE"
