#!/usr/bin/env bash
# Restore a .tgz produced by backup-volume.sh into a NEW or EMPTY volume.
#
# Usage: ./restore-volume.sh ARCHIVE VOLUME
#
# Refuses to restore over existing data: restoring "in place" destroys the evidence and the
# fallback at the same moment. Restore alongside, verify, then switch the application over.
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting container paths

ARCHIVE="${1:?usage: restore-volume.sh ARCHIVE VOLUME}"
VOLUME="${2:?usage: restore-volume.sh ARCHIVE VOLUME}"
IMAGE="alpine:3.22"

if [ ! -f "$ARCHIVE" ]; then
  echo "error: archive '$ARCHIVE' not found" >&2
  exit 1
fi

host_path() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }

SRC_DIR="$(host_path "$(dirname "$ARCHIVE")")"
NAME="$(basename "$ARCHIVE")"

if [ -f "$ARCHIVE.sha256" ]; then
  docker run --rm -v "$SRC_DIR:/backup:ro" "$IMAGE" sh -c "cd /backup && sha256sum -c $NAME.sha256" >/dev/null \
    || { echo "error: checksum mismatch for $NAME; refusing to restore" >&2; exit 1; }
else
  echo "warning: no checksum file next to $NAME; integrity not verified" >&2
fi

if docker volume inspect "$VOLUME" >/dev/null 2>&1; then
  if [ -n "$(docker run --rm -v "$VOLUME:/data:ro" "$IMAGE" ls -A /data)" ]; then
    echo "error: volume '$VOLUME' is not empty; restore into a new volume instead" >&2
    exit 1
  fi
else
  docker volume create --label course=docker-practice "$VOLUME" >/dev/null
fi

docker run --rm \
  -v "$VOLUME:/data" \
  -v "$SRC_DIR:/backup:ro" \
  "$IMAGE" tar xzf "/backup/$NAME" -C /data

echo "restored $NAME into volume '$VOLUME'"
docker run --rm -v "$VOLUME:/data:ro" "$IMAGE" ls -ln /data
