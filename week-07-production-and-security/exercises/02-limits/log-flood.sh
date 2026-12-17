#!/usr/bin/env bash
# Exercise 2 part D: write about 20 MB of log lines with different logging configurations, then
# measure how much Docker kept. The kept bytes are what fills a host's disk when nobody rotates logs.
#   ./log-flood.sh
set -uo pipefail
export MSYS_NO_PATHCONV=1
LINES=200000   # 200,000 lines of 100 bytes, about 20 MB

flood() {   # flood "label" docker-run-flags...
  local label=$1; shift
  local name=w7-logs-$RANDOM
  docker run -d --name "$name" "$@" alpine:3.22 \
    sh -c "i=0; while [ \$i -lt $LINES ]; do printf '%099d\n' \$i; i=\$((i+1)); done" >/dev/null
  docker wait "$name" >/dev/null
  local kept first
  if ! docker logs "$name" >/dev/null 2>&1; then
    printf '  %-44s kept nothing readable: %s\n' "$label" "$(docker logs "$name" 2>&1 | head -1 | sed 's/^Error response from daemon: //')"
  else
    kept=$(docker logs "$name" 2>&1 | wc -c)
    first=$(docker logs "$name" 2>&1 | head -1 | sed 's/^0*//')
    printf '  %-44s kept %6.1f MB, oldest line kept: %s\n' "$label" "$(awk -v b="$kept" 'BEGIN { print b / 1000000 }')" "${first:-0}"
  fi
  docker rm "$name" >/dev/null
}

echo "daemon default log driver: $(docker info -f '{{.LoggingDriver}}')"
flood "json-file, no options (the default)"
flood "json-file, max-size=1m, max-file=3"   --log-driver json-file --log-opt max-size=1m --log-opt max-file=3
flood "local, no options"                    --log-driver local
flood "local, max-size=1m, max-file=3"       --log-driver local --log-opt max-size=1m --log-opt max-file=3
flood "none"                                 --log-driver none
