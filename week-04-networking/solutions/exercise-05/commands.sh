#!/usr/bin/env bash
# Exercise 5 - the troubleshooting lab: symptom, evidence, cause, fix, verify for all five labs
set -euo pipefail
export MSYS_NO_PATHCONV=1
DEVNULL=/dev/null; [ -n "${MSYSTEM:-}" ] && DEVNULL=NUL   # native curl.exe cannot open /dev/null
L=(--label course=docker-practice --label week04-lab=true)   # fixes are labelled too, so teardown.sh removes them
NETSHOOT=nicolaka/netshoot:v0.14
IMAGE=week04-relay:1.0
LAB="$(dirname "$0")/../../exercises/lab"

"$LAB/setup.sh" >/dev/null

brief() { tr -d '\n' | grep -oE '"(ok|phase|errorCode|latencyMs|resolvedAddress)": ?[^,}]*' | tr -d ' "' | tr '\n' ' '; echo; }
call() { curl -s -m 10 "http://127.0.0.1:1820$1/upstream" | brief; }
wait_up() { for _ in $(seq 1 20); do curl -sf "http://127.0.0.1:1820$1/health" >/dev/null 2>&1 && return; sleep 0.5; done; }
upstream_of() { docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" | grep '^UPSTREAM_URL='; }
nets_of() { docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$1"; }

echo "===== lab1"
echo "symptom:  $(call 1)"
echo "evidence: web on [$(nets_of lab1-web)] api on [$(nets_of lab1-api)]; $(upstream_of lab1-web)"
docker exec lab1-web grep nameserver /etc/resolv.conf
docker network create "${L[@]}" lab1-net >/dev/null
docker network connect lab1-net lab1-api
docker network connect lab1-net lab1-web
echo "fixed:    $(call 1)"

echo "===== lab2"
echo "symptom:  $(call 2)"
echo "evidence: $(upstream_of lab2-web); $(docker port lab2-api)"
docker run --rm --network container:lab2-api "$NETSHOOT" ss -lnt | grep -E ':(8080|18212) '
docker rm -f lab2-web lab2-api >/dev/null
docker run -d "${L[@]}" --name lab2-api --network lab2-net -e SERVICE_NAME=lab2-api "$IMAGE" >/dev/null   # nothing calls it from the host: no -p
docker run -d "${L[@]}" --name lab2-web --network lab2-net -p 127.0.0.1:18202:8080 -e SERVICE_NAME=lab2-web \
  -e UPSTREAM_URL=http://lab2-api:8080/whoami "$IMAGE" >/dev/null
wait_up 2; echo "fixed:    $(call 2)"

echo "===== lab3"
echo "symptom:  $(call 3)"
echo "evidence: $(upstream_of lab3-web); api env: $(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' lab3-api | grep BIND_HOST)"
docker run --rm --network container:lab3-api "$NETSHOOT" ss -lnt | grep ':8080 '
docker rm -f lab3-api >/dev/null
docker run -d "${L[@]}" --name lab3-api --network lab3-net -e SERVICE_NAME=lab3-api "$IMAGE" >/dev/null
sleep 1; echo "fixed:    $(call 3)"

echo "===== lab4"
echo "symptom:  $(call 4)"
echo "evidence: web on [$(nets_of lab4-web)] api on [$(nets_of lab4-api)]; $(upstream_of lab4-web)"
docker network connect lab4-front lab4-api
docker rm -f lab4-web >/dev/null
docker run -d "${L[@]}" --name lab4-web --network lab4-front -p 127.0.0.1:18204:8080 -e SERVICE_NAME=lab4-web \
  -e UPSTREAM_URL=http://lab4-api:8080/whoami "$IMAGE" >/dev/null
wait_up 4; echo "fixed:    $(call 4)"

echo "===== lab5"
echo "symptom from host: curl exit $(curl -s -m 5 -o "$DEVNULL" http://127.0.0.1:18205/upstream 2>/dev/null; echo $?)"
echo "evidence: docker port [$(docker port lab5-web)]; internal=$(docker network inspect -f '{{.Internal}}' lab5-net)"
echo "symptom inside: $(docker run --rm --network container:lab5-web "$NETSHOOT" curl -s http://127.0.0.1:8080/upstream | brief)"
docker network create "${L[@]}" lab5-egress >/dev/null
docker network connect lab5-egress lab5-web
wait_up 5; echo "fixed:    $(call 5)"

"$LAB/teardown.sh"
