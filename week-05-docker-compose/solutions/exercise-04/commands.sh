#!/usr/bin/env bash
# Exercise 4 - the development loop: rebuild versus bind mount versus develop.watch, timed from save
# to the API serving the change. The override files in this folder are the solution.
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
cd "$HERE/../../exercises/04-dev-loop"

RUNS="${RUNS:-5}"
./measure-reload.sh rebuild "$RUNS"
./measure-reload.sh watch   "$RUNS" "$HERE/compose.watch.yaml"
# On Docker Desktop for Windows this mode never reloads (Week 03, exercise 3); a short timeout keeps
# the script quick. On Linux, or with the project inside the WSL 2 filesystem, expect it to work.
TIMEOUT_S="${TIMEOUT_S:-15}" ./measure-reload.sh bind 3 "$HERE/compose.bind.yaml"

rm -rf workdir
