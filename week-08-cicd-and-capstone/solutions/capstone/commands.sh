#!/usr/bin/env bash
# Capstone - release the image the way the week says to, deploy it, verify all eight rows, then
# break three of them one at a time and confirm the checker notices.
#
# The last part is the part that matters. A verify.sh that has never gone red has never been tested,
# and a rubric script that prints `ok` for a row it does not actually check is worse than no script
# at all, because it manufactures confidence.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
APP="$HERE/../../../week-07-production-and-security/exercises/app"
REGISTRY=127.0.0.1:5000
REF="$REGISTRY/jobs"
COSIGN_IMAGE=gcr.io/projectsigstore/cosign:v2.6.1
KEYS="$HERE/.keys"
WORK="$HERE/.work"
export PROXY_PORT=18910
export COMPOSE_PROGRESS=quiet

# The credential helper on Docker Desktop fails on a build that needs no credentials at all; an
# empty config.json gives it nothing to ask. See week 07 exercise 5.
mkdir -p "$WORK/dockercfg" && printf '{}' > "$WORK/dockercfg/config.json"
export DOCKER_CONFIG="$WORK/dockercfg"

stack() { docker compose -f "$HERE/compose.prod.yaml" "$@"; }
cosign() { docker run --rm --network host -e COSIGN_PASSWORD="" -w /k -v "$KEYS:/k" "$COSIGN_IMAGE" "$@"; }
index_digest() { docker buildx imagetools inspect "$1" --raw 2>/dev/null | sha256sum | awk '{ print "sha256:" $1 }'; }
cleanup() {
  APP_IMAGE=unused stack down -v --remove-orphans >/dev/null 2>&1
  docker rm -f w8-registry >/dev/null 2>&1
  docker buildx rm w8builder >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

rm -rf "$WORK/overrides"; mkdir -p "$WORK/overrides" "$HERE/secrets"
chmod 777 "$KEYS" 2>/dev/null
rm -rf "$KEYS"; mkdir -p "$KEYS"; chmod 777 "$KEYS"   # the cosign image runs as uid 65532

# The password is generated, never committed: the repository's .gitignore excludes secrets/.
openssl rand -hex 24 > "$HERE/secrets/db_password.txt" 2>/dev/null \
  || head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$HERE/secrets/db_password.txt"

docker rm -f w8-registry >/dev/null 2>&1
docker run -d --name w8-registry -p "$REGISTRY:5000" registry:3 >/dev/null
docker buildx rm w8builder >/dev/null 2>&1
docker buildx create --name w8builder --driver docker-container --driver-opt network=host \
  --driver-opt env.http_proxy= >/dev/null
sleep 2

echo "== A. release: build with attestations, push, sign, verify =="
docker buildx build --builder w8builder --sbom=true --provenance=mode=max \
  -t "$REF:capstone" --push "$APP" >"$WORK/build.log" 2>&1
echo "  build exit: $?"
DIGEST=$(index_digest "$REF:capstone")
IMAGE="$REF@$DIGEST"
echo "  digest:     $DIGEST"
printf '  attestation manifest present: %s\n' \
  "$(docker buildx imagetools inspect "$REF:capstone" --raw 2>/dev/null | grep -q attestation-manifest && echo yes || echo no)"

cosign generate-key-pair >/dev/null 2>&1
echo "  key pair:   $(ls "$KEYS" | tr '\n' ' ')"
cosign sign --key /k/cosign.key --tlog-upload=false --yes \
  --allow-insecure-registry --allow-http-registry "$IMAGE" >/dev/null 2>&1
echo "  sign exit:  $?"
cosign verify --key /k/cosign.pub --insecure-ignore-tlog=true \
  --allow-insecure-registry --allow-http-registry "$IMAGE" >/dev/null 2>&1
GATE=$?
echo "  verify exit: $GATE"
# The gate, not a report. Nothing is deployed unless the signature checks out.
[ "$GATE" = 0 ] || { echo "  signature did not verify - refusing to deploy"; exit 1; }

echo
echo "== B. deploy the verified digest =="
export APP_IMAGE="$IMAGE"
start=$(date +%s.%N)
stack up -d --wait --wait-timeout 180 >"$WORK/up.log" 2>&1
rc=$?
echo "  up -d --wait exit: $rc, cold start $(awk -v s="$start" -v e="$(date +%s.%N)" 'BEGIN { printf "%.1f", e - s }') s"
echo "  GET /: $(curl -s --max-time 5 "http://127.0.0.1:$PROXY_PORT/" | head -c 80)"

echo
echo "== C. verify all eight rows =="
bash "$HERE/verify.sh"
echo "  verify.sh exit: $?"

echo
echo "== D. break one row at a time and confirm the checker goes red =="
# SKIP_RESTART=1 for these: row 3 cycles the whole stack and is not what is under test here. The
# script reports a skipped row as FAIL on purpose, so row 3 is expected in every list below.
cat > "$WORK/overrides/row7.yaml" <<'YAML'
services:
  api:
    read_only: false
YAML
cat > "$WORK/overrides/row4.yaml" <<'YAML'
services:
  db:
    ports: ["127.0.0.1:15432:5432"]
YAML

broke() {   # broke LABEL [extra -f args...]
  printf '  %s\n' "$1"
  shift
  docker compose -f "$HERE/compose.prod.yaml" "$@" up -d --wait --wait-timeout 120 >/dev/null 2>&1
  SKIP_RESTART=1 bash "$HERE/verify.sh" 2>/dev/null | grep FAIL | sed 's/^ */    /'
}

broke "row 7 broken: read_only: false on the api" -f "$WORK/overrides/row7.yaml"
broke "row 4 broken: the database publishes a port" -f "$WORK/overrides/row4.yaml"

printf '  %s\n' "row 8 broken: deployed by tag instead of digest"
APP_IMAGE="$REF:capstone" stack up -d --wait --wait-timeout 120 >/dev/null 2>&1
APP_IMAGE="$REF:capstone" SKIP_RESTART=1 bash "$HERE/verify.sh" 2>/dev/null | grep FAIL | sed 's/^ */    /'

printf '  %s\n' "nothing broken, for comparison"
APP_IMAGE="$IMAGE" stack up -d --wait --wait-timeout 120 >/dev/null 2>&1
SKIP_RESTART=1 bash "$HERE/verify.sh" 2>/dev/null | grep FAIL | sed 's/^ */    /'

echo
echo "== E. a measurement to put in the write-up =="
printf '  image size:        %s MB\n' \
  "$(docker image inspect "$IMAGE" --format '{{.Size}}' 2>/dev/null | awk '{ printf "%.1f", $1 / 1048576 }')"
printf '  services:          %s\n' "$(stack ps -a --services | grep -c .)"
printf '  published ports:   %s\n' "$(stack ps --format '{{.Ports}}' | grep -o '127.0.0.1:[0-9]*' | sort -u | tr '\n' ' ')"
printf '  total memory cap:  %s MB\n' \
  "$(for s in proxy api worker migrate db redis; do
       docker inspect --format '{{.HostConfig.Memory}}' "$(stack ps -a -q $s | head -1)" 2>/dev/null
     done | awk '{ t += $1 } END { printf "%.0f", t / 1048576 }')"
