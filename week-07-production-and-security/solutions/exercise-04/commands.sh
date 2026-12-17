#!/usr/bin/env bash
# Exercise 4 - move the database password out of the environment and into a file, and prove it.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
EX="$HERE/../../exercises"
STACK="$EX/stack"
HARD="$HERE/../exercise-01/compose.hardened.yaml"
SEC="$HERE/compose.secrets.yaml"
PASSWORD='w7-correct-horse-battery'
ROTATED='w7-rotated-password-v2'

base()    { docker compose -f "$STACK/compose.yaml" "$@"; }
secrets() { docker compose -f "$STACK/compose.yaml" -f "$SEC" "$@"; }
hardsec() { docker compose -f "$STACK/compose.yaml" -f "$HARD" -f "$SEC" "$@"; }
write_env() { printf 'PGPASSWORD=%s\nPROXY_PORT=18700\nLOG_LEVEL=info\nWORK_MS=200\n' "$1" > "$STACK/.env"; }
# `down -v` returns before the daemon has finished releasing the volumes, so an immediate `up` can
# fail with "volume is in use". Report that instead of swallowing it: a silent `up` failure turns
# every later check into a misleading "blocked".
up_or_report() {   # up_or_report compose-function
  local fn=$1 log; log=$(mktemp)
  sleep 2
  if ! "$fn" up -d --wait >"$log" 2>&1; then
    echo "  up failed:"; tail -4 "$log" | sed 's/^/    /'
  fi
  rm -f "$log"
}

echo "== A. the password as an environment variable: where it ends up =="
rm -rf "$STACK/secrets"
write_env "$PASSWORD"
base down -v >/dev/null 2>&1
up_or_report base
"$EX/04-secrets/find-secret.sh"

echo
echo "== B. the same password delivered as a file =="
mkdir -p "$STACK/secrets"
echo "$PASSWORD" > "$STACK/secrets/db_password.txt"   # `echo` appends a newline on purpose
write_env 'placeholder-not-the-password'              # only to satisfy ${PGPASSWORD:?} in the base file
base down -v >/dev/null 2>&1
up_or_report secrets
secrets ps --format '  {{.Service}}: {{.Status}}'
echo "  PGPASSWORD left in the merged configuration: $(secrets config | grep -c 'PGPASSWORD:') (the x-app-env extension block, not a service)"
"$EX/04-secrets/find-secret.sh" "$SEC"

echo
echo "== C. what the container actually has =="
api=$(secrets ps -q api)
docker exec "$api" sh -c 'echo "  /run/secrets:"; ls -ln /run/secrets/ | sed "s/^/    /"'
echo "  mount: $(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/run/secrets/db_password"}}{{.Type}}, writable={{.RW}}{{end}}{{end}}' "$api")"
echo "  readable by the app user (uid $(docker exec "$api" id -u)): $(docker exec "$api" sh -c 'cat /run/secrets/db_password >/dev/null 2>&1 && echo yes || echo no')"
echo "  bytes in the file: $(docker exec "$api" sh -c 'wc -c < /run/secrets/db_password' | tr -d ' ') for a ${#PASSWORD}-character password"
echo "  print-config.js: $(docker exec "$api" node src/print-config.js)"
echo "  a job still round-trips: $(curl -s -m 10 -X POST -H 'content-type: application/json' -d '{"text":"secrets work"}' http://127.0.0.1:18700/jobs | cut -c1-46)..."
echo
echo "  A Compose file secret is a read-only bind mount and nothing else: it does not change the"
echo "  file's owner or mode. Every file on a Windows drive reports 0777, which hides that, so here"
echo "  is the same check with the file on a Linux filesystem, owner $(id -u), mode 600:"
tmp=$(mktemp -d)
echo "$PASSWORD" > "$tmp/db_password.txt"
chmod 600 "$tmp/db_password.txt"
for uid in 1000 1001; do
  printf '    container uid %-5s %s\n' "$uid" "$(docker run --rm -u "$uid" -v "$tmp/db_password.txt:/run/secrets/db_password:ro" week07-jobs:1.0 \
    sh -c 'printf "%s %s:%s -> " "$(stat -c %A /run/secrets/db_password)" "$(stat -c %u /run/secrets/db_password)" "$(stat -c %g /run/secrets/db_password)"; cat /run/secrets/db_password >/dev/null 2>&1 && echo readable || echo EACCES' 2>&1 | tr -d '\n')"
done
rm -rf "$tmp"

echo
echo "== D. exercise 1's probe 5, revisited on the hardened stack =="
# A fresh volume: part B's pgdata was written by a Postgres running as root, and the hardened stack
# starts Postgres as UID 70, which cannot read it. That is exercise 1's caveat, in practice.
hardsec down -v >/dev/null 2>&1
up_or_report hardsec
hardsec ps --format '  {{.Service}}: {{.Status}}'
"$EX/01-harden/attack.sh" "$HARD" "$SEC" | sed -n '/attacker actions/,$p'

echo
echo "== E. rotating the password on an existing volume =="
echo "$ROTATED" > "$STACK/secrets/db_password.txt"
hardsec up -d --force-recreate api >/dev/null 2>&1   # no --wait: this is expected to fail
sleep 20
hardsec ps -a --format '  {{.Service}}: {{.State}} (exit {{.ExitCode}})' migrate api
echo "  migrate said: $(docker logs "$(hardsec ps -aq migrate | head -1)" 2>&1 | grep -oE '"code":"[^"]*","err":"[^"]*"' | tail -1)"
echo "  GET /ready through the proxy: $(curl -s -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:18700/ready) (nginx has no API to forward to)"
echo "  POSTGRES_PASSWORD_FILE is still set on db, but initdb only runs once, on an empty volume."
echo "  rotating it in the database as well:"
hardsec exec -T db psql -U jobs -d jobs -c "ALTER USER jobs PASSWORD '$ROTATED'" | sed 's/^/    /'
hardsec up -d --force-recreate api >/dev/null 2>&1
sleep 10
echo "  GET /ready after ALTER USER: $(curl -s -m 10 http://127.0.0.1:18700/ready)"

echo
echo "== F. where the password still is =="
echo "  on the host, in the project directory:"
ls -l "$STACK/secrets/db_password.txt" | awk '{ printf "    mode %s, owner %s, %s bytes\n", $1, $3, $5 }'
echo "  named in docker inspect, as a bind mount:"
docker inspect -f '{{range .Mounts}}{{if eq .Destination "/run/secrets/db_password"}}    {{.Type}} {{.Source}}{{end}}{{end}}' "$(hardsec ps -q api)"
echo "  inside the container, for anyone who can run docker exec:"
echo "    $(docker exec "$(hardsec ps -q api)" sh -c 'wc -c < /run/secrets/db_password' | tr -d ' ') bytes at /run/secrets/db_password"
echo "  and in Postgres, as a SCRAM verifier:"
hardsec exec -T db psql -U jobs -d jobs -tAc "SELECT left(rolpassword, 16) || '...' FROM pg_authid WHERE rolname = 'jobs'" | sed 's/^/    /'

write_env "$PASSWORD"
