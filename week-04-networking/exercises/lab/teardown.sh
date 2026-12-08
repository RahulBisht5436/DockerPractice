#!/usr/bin/env bash
# Removes only resources labelled week04-lab=true (containers first, then networks).
set -euo pipefail

containers=$(docker ps -aq --filter label=week04-lab=true)
[ -n "$containers" ] && docker rm -f $containers >/dev/null
networks=$(docker network ls -q --filter label=week04-lab=true)
[ -n "$networks" ] && docker network rm $networks >/dev/null
echo "week 04 lab removed"
