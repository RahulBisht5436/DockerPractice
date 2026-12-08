#!/usr/bin/env bash
# Exercise 4 - segmentation: front/back networks, a multi-homed api, an --internal back end
set -euo pipefail
export MSYS_NO_PATHCONV=1
P="${P:-18095}"
URL="http://127.0.0.1:$P"
L=(--label course=docker-practice)
NETSHOOT=nicolaka/netshoot:v0.14

docker rm -f web api db probe >/dev/null 2>&1 || true
docker network rm w4-front w4-back >/dev/null 2>&1 || true
cd "$(dirname "$0")/../../exercises/app"
docker build -q -t week04-relay:1.0 . >/dev/null

brief() { tr -d '\n' | grep -oE '"(ok|phase|errorCode|latencyMs|resolvedAddress|service)": ?[^,}]*' | tr -d ' "' | tr '\n' ' '; echo; }
wait_up() { for _ in $(seq 1 20); do curl -sf "$URL/health" >/dev/null 2>&1 && return; sleep 0.5; done; }
web() { docker rm -f web >/dev/null 2>&1 || true; docker run -d "${L[@]}" --name web --network w4-front -p "127.0.0.1:$P:8080" -e SERVICE_NAME=web -e "UPSTREAM_URL=$1" week04-relay:1.0 >/dev/null; wait_up; }
# Call /upstream from inside a container's own network namespace (works even when nothing is published)
inside() { docker run --rm --network "container:$1" "$NETSHOOT" curl -s "http://127.0.0.1:8080/upstream" | brief; }

# 1. Networks and the two back tiers
docker network create "${L[@]}" w4-front >/dev/null
docker network create "${L[@]}" --internal w4-back >/dev/null
docker run -d "${L[@]}" --name db --network w4-back -e SERVICE_NAME=db -e UPSTREAM_URL=http://example.com/ week04-relay:1.0 >/dev/null
docker run -d "${L[@]}" --name api --network w4-front -e SERVICE_NAME=api -e UPSTREAM_URL=http://db:8080/whoami week04-relay:1.0 >/dev/null
docker network connect w4-back api
DB_IP=$(docker inspect -f '{{(index .NetworkSettings.Networks "w4-back").IPAddress}}' db)

# 2-3. Prove every rule
web http://api:8080/whoami
echo "web -> api (name):     $(curl -s "$URL/upstream" | brief)"
echo "api -> db  (name):     $(inside api)"
web http://db:8080/whoami
echo "web -> db  (name):     $(curl -s "$URL/upstream" | brief)"
web "http://$DB_IP:8080/whoami"
echo "web -> db  (IP $DB_IP): $(curl -s "$URL/upstream" | brief)"
echo "db  -> internet:       $(inside db)"
echo "db published port?     [$(docker port db)]"

# 4. A multi-homed container has one interface per network
docker run --rm --network container:api "$NETSHOOT" ip -br -4 addr | grep -v '^lo'

# 5. No client timeout: how long does a dropped connection hang? (this step takes about two minutes)
docker run --rm --network w4-front "$NETSHOOT" sh -c \
  "curl -s -o /dev/null -w 'curl gave up after %{time_total}s, ' http://$DB_IP:8080/; echo exit=\$?" || true

# 6. Disconnect api from the back network while running
docker network disconnect w4-back api
echo "after disconnect, api -> db: $(inside api)"
docker network connect w4-back api
echo "after reconnect,  api -> db: $(inside api)"

# 7. --network none: loopback only
docker run --rm --network none "$NETSHOOT" ip -br addr

docker rm -f web api db >/dev/null
docker network rm w4-front w4-back >/dev/null
