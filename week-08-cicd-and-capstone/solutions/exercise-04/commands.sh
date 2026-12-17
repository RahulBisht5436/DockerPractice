#!/usr/bin/env bash
# Exercise 4 - release by digest, roll back, and find out what a rollback does not roll back.
#
# Both versions are built from copies of the application in $WORK, never from the working tree.
# A release experiment that edits the repository in place is one interrupted run away from leaving
# someone's checkout in a state they cannot explain.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
W8="$HERE/../.."
APP="$HERE/../../../week-07-production-and-security/exercises/app"
DEPLOY="$W8/exercises/04-release/compose.deploy.yaml"
REGISTRY=127.0.0.1:5000
PORT=18900
BASE="http://127.0.0.1:$PORT"
WORK="$HERE/.work"

export APP_PORT=$PORT PGPASSWORD=w8-deploy-password LOG_LEVEL=warn
# Every service in the deploy file takes its image from ${APP_IMAGE:?...}, so even `compose logs`
# refuses to run without it. Interpolation happens before Compose looks at the subcommand.
compose() { APP_IMAGE="${APP_IMAGE:-unused}" docker compose -f "$DEPLOY" "$@"; }
cleanup() {
  compose down -v --remove-orphans >/dev/null 2>&1
  docker rm -f w8-registry >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT
rm -rf "$WORK"; mkdir -p "$WORK/dockercfg" && printf '{}' > "$WORK/dockercfg/config.json"
export DOCKER_CONFIG="$WORK/dockercfg"

docker rm -f w8-registry >/dev/null 2>&1
docker run -d --name w8-registry -p "$REGISTRY:5000" registry:3 >/dev/null
sleep 2

# ---- two versions of the application, as two build contexts ------------------------------------
cp -r "$APP" "$WORK/v1.0.0"
cp -r "$APP" "$WORK/v1.1.0"
rm -rf "$WORK/v1.0.0/node_modules" "$WORK/v1.1.0/node_modules"

V="$WORK/v1.1.0/src"
# 1. A visible change, so "which version is running" is answerable from outside.
sed -i "s/|| 'hello'/|| 'hello from 1.1.0'/" "$V/config.js"
# 2. A schema change that renames a column, and the code to match it. Renaming is the canonical
#    breaking migration: the new code cannot read the old schema and the old code cannot read the
#    new one, so there is no moment at which both versions work.
sed -i "s|CREATE INDEX IF NOT EXISTS jobs_status_idx ON jobs (status);|CREATE INDEX IF NOT EXISTS jobs_status_idx ON jobs (status);\nDO \$\$ BEGIN\n  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'jobs' AND column_name = 'text') THEN\n    ALTER TABLE jobs RENAME COLUMN text TO body;\n  END IF;\nEND \$\$;|" "$V/migrate.js"
#    `body AS text` keeps the HTTP response identical, so the only difference between the versions
#    that a client can see is the greeting. The breakage is purely at the schema boundary.
sed -i 's|INSERT INTO jobs (text) VALUES|INSERT INTO jobs (body) VALUES|' "$V/api.js"
sed -i 's|SELECT id, text, status|SELECT id, body AS text, status|g' "$V/api.js"
sed -i "s|RETURNING text|RETURNING body AS text|" "$V/worker.js"
grep -q 'body AS text' "$V/api.js" && grep -q 'RENAME COLUMN' "$V/migrate.js" \
  || { echo "the 1.1.0 patches did not apply"; exit 1; }

index_digest() { docker buildx imagetools inspect "$1" --raw 2>/dev/null | sha256sum | awk '{ print "sha256:" $1 }'; }
release() {   # release VERSION CONTEXT -> digest
  docker build -q -t "$REGISTRY/jobs:$1" "$2" >/dev/null
  docker push -q "$REGISTRY/jobs:$1" >/dev/null 2>&1
  index_digest "$REGISTRY/jobs:$1"
}
deploy() {   # deploy DIGEST
  APP_IMAGE="$REGISTRY/jobs@$1" compose up -d --wait --wait-timeout 90 >"$WORK/up.log" 2>&1
  echo $?
}
running() { docker inspect --format '{{.Image}}' week08-deploy-api-1 2>/dev/null; }
get() { curl -s --max-time 5 "$BASE$1"; }
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$BASE$1"; }

echo "== A. release 1.0.0 and deploy it by digest =="
D100=$(release 1.0.0 "$WORK/v1.0.0")
echo "  1.0.0 digest: $D100"
echo "  deploy exit:  $(deploy "$D100")"
echo "  GET /:        $(get / | head -c 80)"
JOB=$(curl -s -X POST -H 'content-type: application/json' -d '{"text":"release one"}' "$BASE/jobs" \
  | sed -n 's/.*"id":"\?\([0-9]*\)"\?.*/\1/p')
sleep 3
echo "  job $JOB:      $(get "/jobs/$JOB" | head -c 90)"
echo "  what Compose resolved to:"
APP_IMAGE="$REGISTRY/jobs@$D100" compose config | grep -m1 'image:.*jobs' | sed 's/^/    /'

echo
echo "== B. release 1.1.0 and deploy it =="
D110=$(release 1.1.0 "$WORK/v1.1.0")
echo "  1.1.0 digest: $D110"
echo "  different from 1.0.0: $([ "$D100" = "$D110" ] && echo no || echo yes)"
echo "  deploy exit:  $(deploy "$D110")"
echo "  GET /:        $(get / | head -c 80)"
echo "  the column after 1.1.0's migration:"
compose exec -T db psql -U jobs -d jobs -t -c \
  "SELECT string_agg(column_name, ', ' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_name = 'jobs'" \
  2>/dev/null | tr -d '\r' | sed 's/^ */    /' | grep .
echo "  job $JOB still readable: $(get "/jobs/$JOB" | head -c 70)"

echo
echo "== C. roll back to 1.0.0, under load =="
# A tight client loop rather than an impression. Rollback is the operation nobody rehearses, so
# "it felt quick" is the usual quality of evidence available afterwards.
( ok=0; bad=0
  end=$(( $(date +%s) + 60 ))
  while [ "$(date +%s)" -lt "$end" ]; do
    if [ "$(code /)" = "200" ]; then ok=$((ok + 1)); else bad=$((bad + 1)); fi
    sleep 0.1
  done
  echo "$ok $bad" > "$WORK/load.txt" ) &
LOADPID=$!
sleep 3
start=$(date +%s.%N)
rc=$(deploy "$D100")
end=$(date +%s.%N)
echo "  rollback exit: $rc, took $(awk -v s="$start" -v e="$end" 'BEGIN { printf "%.1f", e - s }') s"
wait $LOADPID
read -r ok bad < "$WORK/load.txt"
echo "  requests during the window: $ok served, $bad failed"
echo "  GET /:         $(get / | head -c 80)"
echo "  running image is 1.0.0: $([ "$(running)" = "$(docker image inspect "$REGISTRY/jobs:1.0.0" --format '{{.Id}}')" ] && echo yes || echo 'see below')"

echo
echo "== D. what the rollback did not roll back =="
echo "  columns in the jobs table now:"
compose exec -T db psql -U jobs -d jobs -t -c \
  "SELECT string_agg(column_name, ', ' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_name = 'jobs'" \
  2>/dev/null | tr -d '\r' | sed 's/^ */    /' | grep .
echo "  the old code against the new schema:"
printf '    %-28s %s\n' "GET /health"   "$(code /health)"
printf '    %-28s %s\n' "GET /ready"    "$(code /ready)"
printf '    %-28s %s\n' "GET /"         "$(code /)"
printf '    %-28s %s\n' "GET /jobs"     "$(code /jobs)"
printf '    %-28s %s\n' "POST /jobs"    "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
  -X POST -H 'content-type: application/json' -d '{"text":"after rollback"}' "$BASE/jobs")"
echo "  what the API logged:"
compose logs --tail 60 api 2>/dev/null | grep -i 'error\|does not exist' | tail -2 | cut -c1-200 | sed 's/^/    /'

echo
echo "== E. a tag is not a release =="
docker tag "$REGISTRY/jobs:1.1.0" "$REGISTRY/jobs:1.0.0"
docker push -q "$REGISTRY/jobs:1.0.0" >/dev/null 2>&1
echo "  the 1.0.0 tag was re-pointed at the 1.1.0 image"
echo "    tag 1.0.0 now resolves to: $(index_digest "$REGISTRY/jobs:1.0.0")"
echo "    the 1.0.0 digest is still: $D100"
for ref in "$REGISTRY/jobs:1.0.0" "$REGISTRY/jobs@$D100"; do
  APP_IMAGE="$ref" compose up -d --wait --wait-timeout 90 >/dev/null 2>&1
  printf '    deployed %-74s -> GET / says %s\n' "$ref" "$(get / | sed -n 's/.*"greeting":"\([^"]*\)".*/\1/p')"
done
