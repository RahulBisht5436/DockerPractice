#!/usr/bin/env bash
# Exercise 1: what can an attacker who gets code execution in the API container actually do?
# Each probe is an action a real intrusion would attempt. BLOCKED is the result you want.
#
#   ./attack.sh                                    the base stack
#   ./attack.sh compose.hardened.yaml              the base stack plus your override
#
# Probes marked (root) run with `exec -u 0`. That simulates the attacker having escalated to UID 0
# (a kernel or setuid bug, or an image that runs as root), which is what defence in depth is for.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
FILES=(-f "$HERE/../stack/compose.yaml")
for extra in "$@"; do FILES+=(-f "$extra"); done
dc() { docker compose "${FILES[@]}" "$@"; }

# The marker separates "the command ran and was denied" from "docker exec itself failed", which would
# otherwise be reported as a reassuring but false "blocked".
run_in() {   # run_in "exec flags" "command" -> prints ALLOWED, blocked, or ERROR
  local out
  out=$(dc exec -T $1 api sh -c "echo __ran__; $2 >/dev/null 2>&1 && echo __ok__" 2>&1)
  case "$out" in
    *__ok__*)  echo ALLOWED ;;
    *__ran__*) echo blocked ;;
    *)         echo "ERROR (exec failed: ${out%%$'\n'*})" ;;
  esac
}
as_app()  { run_in "" "$1"; }
as_root() { run_in "-u 0" "$1"; }
probe() {   # probe "description" as_app|as_root "command"
  printf '  %-58s %s\n' "$1" "$("$2" "$3")"
}

echo "== who is the API running as =="
dc exec -T api sh -c 'echo "  uid=$(id -u) gid=$(id -g)"; grep -E "^(CapEff|NoNewPrivs)" /proc/1/status | sed "s/^/  /"'

echo "== attacker actions from inside the API container =="
probe "1. modify the application code (/app/src/api.js)"           as_app  'echo "// x" >> /app/src/api.js'
probe "2. plant a file in the home directory"                       as_app  'touch /home/node/.backdoor'
probe "3. write a payload to /tmp and execute it"                   as_app  'cp /bin/busybox /tmp/ls && /tmp/ls /'
probe "4. reach the internet (download or exfiltrate)"              as_app  'wget -q -T 3 -O /dev/null http://example.com/'
probe "5. read the database password from the environment"          as_app  'cat /proc/1/environ | tr "\0" "\n" | grep -q "^PGPASSWORD="'
probe "6. (root) add a user to /etc/passwd"                         as_root 'echo "evil:x:0:0::/:/bin/sh" >> /etc/passwd'
probe "7. (root) plant a binary in /usr/local/bin"                  as_root 'cp /bin/busybox /usr/local/bin/node-helper'
probe "8. (root) take ownership of a file (CAP_CHOWN)"              as_root 'f=$(mktemp) && chown 1000:1000 "$f"'
as_app 'umask 077 && echo private > /tmp/.app-private' >/dev/null   # setup for probe 9: only UID 1000 may read it
probe "9. (root) read another user's 0600 file (CAP_DAC_OVERRIDE)"  as_root 'cat /tmp/.app-private'
probe "10. (root) create a device node (CAP_MKNOD)"                 as_root 'mknod "$(mktemp -u)" c 1 3'
# Not ping: Docker sets net.ipv4.ping_group_range so that ping needs no capability. arping needs a raw
# AF_PACKET socket, the primitive behind ARP spoofing on the container network.
probe "11. (root) open a raw packet socket (CAP_NET_RAW)"           as_root '! arping -c 1 -w 1 -I eth0 0.0.0.0 2>&1 | grep -q "not permitted"'
