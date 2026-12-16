#!/usr/bin/env bash
# Exercise 4: look for the database password everywhere it commonly leaks, and report where it is found.
#   ./find-secret.sh [extra compose files...]
# Reads the password from ../stack/.env (or from ../stack/secrets/db_password.txt once you have moved
# it there), then searches for it. It prints only where the value was found, never the value itself.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
STACK="$HERE/../stack"
FILES=(-f "$STACK/compose.yaml")
for extra in "$@"; do FILES+=(-f "$extra"); done
dc() { docker compose "${FILES[@]}" "$@"; }

if [ -f "$STACK/secrets/db_password.txt" ]; then
  SECRET=$(tr -d '\r\n' < "$STACK/secrets/db_password.txt")
else
  SECRET=$(sed -n 's/^PGPASSWORD=//p' "$STACK/.env" 2>/dev/null | tr -d '\r')
fi
[ -n "$SECRET" ] || { echo "no password found in secrets/db_password.txt or .env" >&2; exit 1; }

check() {   # check "where" command...
  if "${@:2}" 2>/dev/null | grep -qF -- "$SECRET"; then
    printf '  %-52s %s\n' "$1" "FOUND"
  else
    printf '  %-52s %s\n' "$1" "not found"
  fi
}

echo "searching for the database password (${#SECRET} characters):"
check "docker compose config"                       dc config
for svc in api worker db; do
  id=$(dc ps -q "$svc" | head -1)
  [ -n "$id" ] || { printf '  %-52s %s\n' "$svc" "not running"; continue; }
  check "docker inspect $svc (Config.Env)"           docker inspect -f '{{json .Config.Env}}' "$id"
  check "$svc: /proc/1/environ"                      docker exec "$id" sh -c 'cat /proc/1/environ | tr "\0" "\n"'
  check "$svc: env of a child process"               docker exec "$id" env
  check "$svc: container logs"                       docker logs "$id"
done
check "image history (week07-jobs:1.0)"            docker history --no-trunc week07-jobs:1.0
api=$(dc ps -q api | head -1)
[ -n "$api" ] && check "api: GET /info"            docker exec "$api" wget -qO- http://127.0.0.1:3000/info
