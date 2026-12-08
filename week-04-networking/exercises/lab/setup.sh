#!/usr/bin/env bash
# Week 04 troubleshooting lab: creates five broken "web -> api" pairs.
# Every resource is labelled week04-lab=true so teardown.sh removes exactly these and nothing else.
# Do not read this file before doing exercise 5: the commands below are the answers.
set -euo pipefail
export MSYS_NO_PATHCONV=1

IMAGE=week04-relay:1.0
LABELS=(--label course=docker-practice --label week04-lab=true)

docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -q -t "$IMAGE" "$(dirname "$0")/../app" >/dev/null
"$(dirname "$0")/teardown.sh" >/dev/null 2>&1 || true

svc() { docker run -d "${LABELS[@]}" -e SERVICE_NAME="$1" "${@:2}" "$IMAGE" >/dev/null; }

# lab1
svc lab1-api --name lab1-api
svc lab1-web --name lab1-web -p 127.0.0.1:18201:8080 -e UPSTREAM_URL=http://lab1-api:8080/whoami

# lab2
docker network create "${LABELS[@]}" lab2-net >/dev/null
svc lab2-api --name lab2-api --network lab2-net -p 127.0.0.1:18212:8080
svc lab2-web --name lab2-web --network lab2-net -p 127.0.0.1:18202:8080 -e UPSTREAM_URL=http://lab2-api:18212/whoami

# lab3
docker network create "${LABELS[@]}" lab3-net >/dev/null
svc lab3-api --name lab3-api --network lab3-net -e BIND_HOST=127.0.0.1
svc lab3-web --name lab3-web --network lab3-net -p 127.0.0.1:18203:8080 -e UPSTREAM_URL=http://lab3-api:8080/whoami

# lab4
docker network create "${LABELS[@]}" lab4-front >/dev/null
docker network create "${LABELS[@]}" lab4-back >/dev/null
svc lab4-api --name lab4-api --network lab4-back
LAB4_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' lab4-api)
svc lab4-web --name lab4-web --network lab4-front -p 127.0.0.1:18204:8080 -e UPSTREAM_URL="http://$LAB4_IP:8080/whoami"

# lab5
docker network create "${LABELS[@]}" --internal lab5-net >/dev/null
svc lab5-web --name lab5-web --network lab5-net -p 127.0.0.1:18205:8080 -e UPSTREAM_URL=http://example.com/

cat <<'EOF'
Lab is up. Each web service should return {"ok": true, ...} from /upstream:

  lab1  curl -s http://127.0.0.1:18201/upstream
  lab2  curl -s http://127.0.0.1:18202/upstream
  lab3  curl -s http://127.0.0.1:18203/upstream
  lab4  curl -s http://127.0.0.1:18204/upstream
  lab5  curl -s http://127.0.0.1:18205/upstream

None of them do. Diagnose each one; exercises/README.md (exercise 5) has the rules.
Remove everything with: ./teardown.sh
EOF
