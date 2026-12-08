#!/usr/bin/env bash
# Exercise 3 - containers and the host: localhost, host.docker.internal, host-gateway, caller IPs
set -euo pipefail
export MSYS_NO_PATHCONV=1
P="${P:-18083}"             # client's host port
BP="${BP:-18090}"           # backend's published host port
URL="http://127.0.0.1:$P"
L=(--label course=docker-practice)

docker rm -f fe >/dev/null 2>&1 || true
docker network inspect w4net >/dev/null 2>&1 || docker network create "${L[@]}" w4net >/dev/null
cd "$(dirname "$0")/../../exercises/app"
docker build -q -t week04-relay:1.0 . >/dev/null
docker inspect be >/dev/null 2>&1 || docker run -d "${L[@]}" --name be --network w4net -p "127.0.0.1:$BP:8080" -e SERVICE_NAME=backend week04-relay:1.0 >/dev/null

brief() { tr -d '\n' | grep -oE '"(ok|phase|errorCode|latencyMs|resolvedAddress|service)": ?[^,}]*' | tr -d ' "' | tr '\n' ' '; echo; }
called_by() { tr -d '\n' | sed -E 's/.*"calledBy": "([^"]+)".*/\1/'; }
wait_up() { for _ in $(seq 1 20); do curl -sf "$URL/health" >/dev/null 2>&1 && return; sleep 0.5; done; }
client() { docker rm -f fe >/dev/null 2>&1 || true; docker run -d "${L[@]}" --name fe --network w4net -p "127.0.0.1:$P:8080" "$@" week04-relay:1.0 >/dev/null; wait_up; }

# 1. localhost inside a container is the container itself
client -e "UPSTREAM_URL=http://localhost:$BP/whoami"
echo "localhost:$BP:            $(curl -s "$URL/upstream" | brief)"

# 2. host.docker.internal reaches the host, and through it the published port
client -e "UPSTREAM_URL=http://host.docker.internal:$BP/whoami"
echo "host.docker.internal:$BP: $(curl -s "$URL/upstream" | brief)"
docker exec fe getent hosts host.docker.internal
docker exec fe grep -c host.docker.internal /etc/hosts || true   # 0 on Docker Desktop: answered by DNS, not /etc/hosts

# 3. --add-host ... host-gateway writes an /etc/hosts entry (required on Linux Engine)
client -e "UPSTREAM_URL=http://host.docker.internal:$BP/whoami" --add-host=host.docker.internal:host-gateway
echo "with host-gateway:          $(curl -s "$URL/upstream" | brief)"
docker exec fe grep host.docker.internal /etc/hosts

# 4. Which caller IP does the backend see?
client -e UPSTREAM_URL=http://be:8080/whoami
FE_IP=$(docker inspect -f '{{.NetworkSettings.Networks.w4net.IPAddress}}' fe)
echo "direct, fe=$FE_IP:          backend saw $(curl -s "$URL/upstream" | called_by)"
client -e "UPSTREAM_URL=http://host.docker.internal:$BP/whoami"
echo "via host.docker.internal:   backend saw $(curl -s "$URL/upstream" | called_by)"
echo "from the host with curl:    backend saw $(curl -s "http://127.0.0.1:$BP/whoami" | called_by)"
echo "w4net gateway:              $(docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' w4net)"

docker rm -f fe >/dev/null
