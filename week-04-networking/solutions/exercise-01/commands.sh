#!/usr/bin/env bash
# Exercise 1 - names, DNS and the default bridge; aliases, round-robin and keep-alive pinning
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting container paths like /etc/resolv.conf
P="${P:-18081}"             # host port for the client; override if it is taken: P=19000 ./commands.sh
URL="http://127.0.0.1:$P"   # 127.0.0.1, not localhost: localhost may resolve to ::1 and reach another process
L=(--label course=docker-practice)
NETSHOOT=nicolaka/netshoot:v0.14

docker rm -f be fe api-1 api-2 >/dev/null 2>&1 || true
docker network rm w4net >/dev/null 2>&1 || true
cd "$(dirname "$0")/../../exercises/app"
docker build -q -t week04-relay:1.0 . >/dev/null

# One line per call: ok, phase, errorCode, latencyMs and the backend's service name.
brief() { tr -d '\n' | grep -oE '"(ok|phase|errorCode|latencyMs|service)": ?[^,}]*' | tr -d ' "' | tr '\n' ' '; echo; }
wait_up() { for _ in $(seq 1 20); do curl -sf "$URL/health" >/dev/null 2>&1 && return; sleep 0.5; done; }
client() { docker rm -f fe >/dev/null 2>&1 || true; docker run -d "${L[@]}" --name fe -p "127.0.0.1:$P:8080" "$@" week04-relay:1.0 >/dev/null; wait_up; }
backend_of() { curl -s "$URL/upstream" | tr -d '\n' | sed -E 's/.*"service": "([^"]+)".*/\1/'; }
tally() { sort | uniq -c | tr '\n' ' '; echo; }

# A1-A3. Default bridge: no name resolution
docker run -d "${L[@]}" --name be -e SERVICE_NAME=backend week04-relay:1.0 >/dev/null
client -e UPSTREAM_URL=http://be:8080/whoami
echo "default bridge, by name: $(curl -s "$URL/upstream" | brief)"   # dns EAI_AGAIN ~5000 ms (Docker Desktop)
docker exec fe cat /etc/resolv.conf                                     # nameserver 192.168.65.7 - the host's resolver

# A4. By IP it works: the network is fine, only names are missing
BE_IP=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' be)
client -e "UPSTREAM_URL=http://$BE_IP:8080/whoami"
echo "default bridge, by IP $BE_IP: $(curl -s "$URL/upstream" | brief)"
docker rm -f be >/dev/null

# B. User-defined network: embedded DNS
docker network create "${L[@]}" w4net >/dev/null
docker run -d "${L[@]}" --name be --network w4net -e SERVICE_NAME=backend week04-relay:1.0 >/dev/null
client --network w4net -e UPSTREAM_URL=http://be:8080/whoami
echo "w4net, by name:          $(curl -s "$URL/upstream" | brief)"
docker exec fe cat /etc/resolv.conf                                     # nameserver 127.0.0.11, options ndots:0
docker run --rm --network w4net "$NETSHOOT" dig +short be
echo "dig be from the default bridge:"
docker run --rm "$NETSHOOT" dig +time=2 +tries=1 be | grep -E 'status|timed out' || true

# C1-C2. Two backends behind one alias
for n in 1 2; do
  docker run -d "${L[@]}" --name "api-$n" --network w4net --network-alias api -e "SERVICE_NAME=api-$n" week04-relay:1.0 >/dev/null
done
docker run --rm --network w4net "$NETSHOOT" dig +short api              # two A records

# C3. keep-alive on (Node's default for this app): one connection, one backend
client --network w4net -e UPSTREAM_URL=http://api:8080/whoami
echo -n "keep-alive on,  20 calls: "; for _ in $(seq 1 20); do backend_of; echo; done | tally

# C4. keep-alive off: a new connection, and a new DNS answer, per call
client --network w4net -e UPSTREAM_URL=http://api:8080/whoami -e UPSTREAM_KEEPALIVE=false
echo -n "keep-alive off, 20 calls: "; for _ in $(seq 1 20); do backend_of; echo; done | tally

# C5. Stop the pinned backend, then bring it back
client --network w4net -e UPSTREAM_URL=http://api:8080/whoami
PINNED=$(backend_of)
echo "pinned to $PINNED; stopping it"
docker stop "$PINNED" >/dev/null
echo -n "after stop,    8 calls: "; for _ in $(seq 1 8); do curl -s "$URL/upstream" | tr -d '\n' | sed -E 's/.*"ok": (true|false).*"service": "([^"]+)".*/\2/; s/.*"errorCode": "([^"]+)".*/FAIL:\1/'; echo; done | tally
docker start "$PINNED" >/dev/null; sleep 2
echo -n "after restart, 8 calls: "; for _ in $(seq 1 8); do backend_of; echo; done | tally

# w4net and be are kept: exercises 2 and 3 use them.
docker rm -f fe api-1 api-2 >/dev/null
