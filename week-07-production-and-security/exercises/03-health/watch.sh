#!/usr/bin/env bash
# Exercise 3: print a line every time a container's state, health or restart count changes.
#   ./watch.sh CONTAINER [seconds]
# Timestamps are relative to when the script started, so you can read detection times directly.
set -uo pipefail
NAME="${1:?usage: ./watch.sh CONTAINER [seconds]}"
DURATION="${2:-90}"
start=$(date +%s.%N)
last=""
while [ "$(awk -v s="$start" -v n="$(date +%s.%N)" 'BEGIN { print (n - s < '"$DURATION"') }')" = 1 ]; do
  now=$(docker inspect -f '{{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}} streak={{.State.Health.FailingStreak}}{{else}}none{{end}} restarts={{.RestartCount}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' "$NAME" 2>/dev/null || echo "gone")
  if [ "$now" != "$last" ]; then
    printf '%7.1fs  %s\n' "$(awk -v s="$start" -v n="$(date +%s.%N)" 'BEGIN { print n - s }')" "$now"
    last="$now"
  fi
  sleep 0.5
done
