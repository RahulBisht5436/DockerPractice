#!/usr/bin/env bash
# Exercise 2 - container port vs published port vs bind address; EXPOSE; the localhost trap
set -euo pipefail
export MSYS_NO_PATHCONV=1
DEVNULL=/dev/null; [ -n "${MSYSTEM:-}" ] && DEVNULL=NUL   # native curl.exe cannot open /dev/null
P="${P:-18082}"             # client's host port
BP="${BP:-18090}"           # backend's published host port
URL="http://127.0.0.1:$P"
L=(--label course=docker-practice)
NETSHOOT=nicolaka/netshoot:v0.14

docker rm -f be be-lo fe exposed >/dev/null 2>&1 || true
docker network inspect w4net >/dev/null 2>&1 || docker network create "${L[@]}" w4net >/dev/null
cd "$(dirname "$0")/../../exercises/app"
docker build -q -t week04-relay:1.0 . >/dev/null

brief() { tr -d '\n' | grep -oE '"(ok|phase|errorCode|latencyMs|resolvedAddress|service)": ?[^,}]*' | tr -d ' "' | tr '\n' ' '; echo; }
wait_up() { for _ in $(seq 1 20); do curl -sf "$1/health" >/dev/null 2>&1 && return; sleep 0.5; done; }
client() { docker rm -f fe >/dev/null 2>&1 || true; docker run -d "${L[@]}" --name fe --network w4net -p "127.0.0.1:$P:8080" -e "UPSTREAM_URL=$1" week04-relay:1.0 >/dev/null; wait_up "$URL"; }

# 1. Backend published on the host
docker run -d "${L[@]}" --name be --network w4net -p "127.0.0.1:$BP:8080" -e SERVICE_NAME=backend week04-relay:1.0 >/dev/null
docker port be                                             # 8080/tcp -> 127.0.0.1:18090

# 2. Calling the PUBLISHED port from another container
client "http://be:$BP/whoami"
echo "be:$BP (published port):  $(curl -s "$URL/upstream" | brief)"
client "http://be:8080/whoami"
echo "be:8080 (container port): $(curl -s "$URL/upstream" | brief)"

# 3. Backend bound to its own loopback
docker run -d "${L[@]}" --name be-lo --network w4net -e SERVICE_NAME=backend-lo -e BIND_HOST=127.0.0.1 week04-relay:1.0 >/dev/null
client "http://be-lo:8080/whoami"
echo "be-lo:8080 (bound 127.0.0.1): $(curl -s "$URL/upstream" | brief)"

# 4. Same error, different cause: look at the listening sockets inside each namespace
echo "--- ss -lnt in be:";    docker run --rm --network container:be    "$NETSHOOT" ss -lnt | grep 8080
echo "--- ss -lnt in be-lo:"; docker run --rm --network container:be-lo "$NETSHOOT" ss -lnt | grep 8080

# 5. EXPOSE is metadata; -P publishes every exposed port on a random host port, on all interfaces
docker image inspect -f '{{json .Config.ExposedPorts}}' week04-relay:1.0
docker run -d "${L[@]}" --name exposed -P week04-relay:1.0 >/dev/null
docker port exposed                                        # 8080/tcp -> 0.0.0.0:32768
docker rm -f exposed >/dev/null

# 6. Bind address on the host side
docker run -d "${L[@]}" --name exposed -p 18091:8080 week04-relay:1.0 >/dev/null
echo "-p 18091:8080           -> $(docker port exposed | tr '\n' ' ')"
echo "-p 127.0.0.1:$BP:8080 -> $(docker port be | tr '\n' ' ')"
docker rm -f exposed >/dev/null

# 7. The localhost trap: only demonstrable if something already listens on [::1]:LP on this host.
#    Set LP to such a port, e.g. LP=3000 ./commands.sh
if [ -n "${LP:-}" ]; then
  docker run -d "${L[@]}" --name exposed -p "127.0.0.1:$LP:8080" -e SERVICE_NAME=container-on-$LP week04-relay:1.0 >/dev/null
  wait_up "http://127.0.0.1:$LP"
  echo "127.0.0.1:$LP -> $(curl -s -m 3 "http://127.0.0.1:$LP/health" | tr -d '\n ')"
  echo "localhost:$LP -> $(curl -s -m 3 -o "$DEVNULL" -w 'HTTP %{http_code} from %{remote_ip}' "http://localhost:$LP/health")"
  docker rm -f exposed >/dev/null
fi

# be and w4net are kept for exercise 3.
docker rm -f fe be-lo >/dev/null
