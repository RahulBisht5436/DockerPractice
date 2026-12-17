#!/usr/bin/env bash
# verify.sh - check the capstone stack against all eight rows of the rubric.
#
#   APP_IMAGE=127.0.0.1:5000/jobs@sha256:... bash verify.sh
#
# Prints one line per row and exits non-zero if any row fails. Every check reads the *running*
# stack or the *built* image, never the Compose source - a check that reads the YAML it is
# supposed to be verifying will happily pass a stack that failed to apply it.
#
# Row 3 cycles the stack (down without -v, then up) and leaves it running. It is last for that
# reason. Pass SKIP_RESTART=1 to leave it out when iterating on the others.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
STACK="$HERE/compose.prod.yaml"
APP_DIR="$HERE/../../../week-07-production-and-security/exercises/app"
PROXY_PORT="${PROXY_PORT:-18910}"
BASE="http://127.0.0.1:$PROXY_PORT"
COSIGN_IMAGE="${COSIGN_IMAGE:-gcr.io/projectsigstore/cosign:v2.6.1}"
COSIGN_PUBKEY="${COSIGN_PUBKEY:-$HERE/.keys/cosign.pub}"
: "${APP_IMAGE:?APP_IMAGE is not set - export the digest reference the stack was deployed with}"

compose() { docker compose -f "$STACK" "$@"; }
APP_SERVICES="api worker migrate"
ALL_SERVICES="proxy api worker migrate db redis"

fails=0
row() {   # row N WEEK VERDICT DETAIL
  if [ "$3" = ok ]; then printf '  row %s  week %s  ok    %s\n' "$1" "$2" "$4"
  else printf '  row %s  week %s  FAIL  %s\n' "$1" "$2" "$4"; fails=$((fails + 1)); fi
}
# Collect failures as text so a row can report everything wrong with it, not just the first thing.
note() { [ -n "$1" ] && printf '%s; ' "$1"; }
cid() { compose ps -a -q "$1" 2>/dev/null | head -1; }
insp() { docker inspect --format "$2" "$1" 2>/dev/null; }

echo "== capstone verification =="
echo "  image: $APP_IMAGE"
echo

# ---- row 1 (week 01): labels and cleanup -------------------------------------------------------
bad=""
total=$(compose ps -a -q | grep -c . )
labelled=$(docker ps -aq --filter label=course=docker-practice \
  --filter "label=com.docker.compose.project=week08-capstone" | grep -c . )
[ "$total" -gt 0 ] && [ "$total" = "$labelled" ] || bad+="$labelled/$total containers labelled, "
vols=$(docker volume ls -q --filter "label=com.docker.compose.project=week08-capstone" | grep -c . )
vlab=$(docker volume ls -q --filter "label=com.docker.compose.project=week08-capstone" \
  --filter label=course=docker-practice | grep -c . )
[ "$vols" -gt 0 ] && [ "$vols" = "$vlab" ] || bad+="$vlab/$vols volumes labelled, "
nets=$(docker network ls -q --filter "label=com.docker.compose.project=week08-capstone" | grep -c . )
nlab=$(docker network ls -q --filter "label=com.docker.compose.project=week08-capstone" \
  --filter label=course=docker-practice | grep -c . )
[ "$nets" = "$nlab" ] || bad+="$nlab/$nets networks labelled, "
row 1 01 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
  "${bad:-$total containers, $vols volumes, $nets networks, all labelled}"

# ---- row 2 (week 02): image hygiene ------------------------------------------------------------
bad=""
cmd=$(docker image inspect "$APP_IMAGE" --format '{{json .Config.Cmd}}' 2>/dev/null)
case "$cmd" in
  '["node"'*) ;;
  *) bad+="Cmd is $cmd, not exec-form node; " ;;
esac
# A shell-form CMD is stored as ["/bin/sh","-c","..."], which is both a PID 1 problem (week 03)
# and the reason `docker stop` takes ten seconds. Checking the array, not the string, is the point.
hist=$(docker history --no-trunc --format '{{.CreatedBy}}' "$APP_IMAGE" 2>/dev/null)
leak=$(printf '%s' "$hist" | grep -ciE 'password=|secret=|_token=|BEGIN [A-Z ]*PRIVATE KEY')
[ "$leak" = 0 ] || bad+="$leak history entries look like credentials; "
di="$APP_DIR/.dockerignore"
for want in node_modules .git secrets; do
  grep -qx "$want/\?" "$di" 2>/dev/null || bad+=".dockerignore missing $want; "
done
row 2 02 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
  "${bad:-exec-form CMD, no credentials in history, .dockerignore covers node_modules/.git/secrets}"

# ---- row 4 (week 04): network isolation --------------------------------------------------------
bad=""
# `docker compose port` prints `:0` for a service with no mapping rather than nothing at all, so a
# `-z` test on its output passes for every service alive or dead. Read the binding from the
# container instead: `{}` is unambiguous.
bindings() { insp "$(cid "$1")" '{{json .HostConfig.PortBindings}}'; }
for s in db redis; do
  [ "$(bindings $s)" = '{}' ] || bad+="$s publishes $(bindings $s); "
done
internal=$(docker network inspect week08-capstone_back --format '{{.Internal}}' 2>/dev/null)
[ "$internal" = true ] || bad+="back network Internal=$internal; "
bindings proxy | grep -q '"HostIp":"127.0.0.1"' || bad+="proxy binding is $(bindings proxy); "
# Proving it is closed, not just unpublished: a connection attempt from the host must be refused.
docker run --rm --network host alpine/socat -T2 - TCP:127.0.0.1:5432 </dev/null >/dev/null 2>&1 \
  && bad+="127.0.0.1:5432 accepted a connection; "
row 4 04 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
  "${bad:-back is internal, db and redis unpublished, proxy on 127.0.0.1:$PROXY_PORT only}"

# ---- row 5 (week 05): one command, correct ordering --------------------------------------------
bad=""
mstate=$(insp "$(cid migrate)" '{{.State.Status}} {{.State.ExitCode}}')
[ "$mstate" = "exited 0" ] || bad+="migrate is '$mstate', want 'exited 0'; "
for s in api db redis; do
  h=$(insp "$(cid $s)" '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}')
  [ "$h" = healthy ] || bad+="$s health is $h; "
done
# The ordering claim, not just the end state: the API cannot have started before migrate finished.
mfin=$(insp "$(cid migrate)" '{{.State.FinishedAt}}')
astart=$(insp "$(cid api)" '{{.State.StartedAt}}')
[[ "$astart" > "$mfin" ]] || bad+="api started at $astart, before migrate finished at $mfin; "
row 5 05 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
  "${bad:-migrate exited 0 before api started; api, db and redis healthy}"

# ---- row 6 (week 06): the image ----------------------------------------------------------------
bad=""
froms=$(grep -ci '^FROM ' "$APP_DIR/Dockerfile")
[ "$froms" -ge 2 ] || bad+="$froms FROM lines, not multi-stage; "
# A plain `grep '^FROM .*@sha256:'` reports this Dockerfile as unpinned, because it pins the base
# in `ARG NODE_IMAGE=` and writes `FROM ${NODE_IMAGE}`. Expand the ARG defaults before judging.
unpinned=$(awk '
  /^ARG[ \t]+[A-Za-z_][A-Za-z0-9_]*=/ { split($2, kv, "="); v[kv[1]] = substr($0, index($0, "=") + 1) }
  /^FROM[ \t]/ {
    img = $2
    while (match(img, /\$\{[A-Za-z_][A-Za-z0-9_]*\}/)) {
      k = substr(img, RSTART + 2, RLENGTH - 3)
      img = substr(img, 1, RSTART - 1) v[k] substr(img, RSTART + RLENGTH)
    }
    if (img !~ /@sha256:[0-9a-f]{64}$/) print img
  }' "$APP_DIR/Dockerfile" | sort -u | tr '\n' ' ')
[ -z "$unpinned" ] || bad+="base not pinned by digest: $unpinned; "
for pm in npm npx yarn; do
  compose exec -T api sh -c "command -v $pm" >/dev/null 2>&1 && bad+="$pm is present in the image; "
done
bytes=$(docker image inspect "$APP_IMAGE" --format '{{.Size}}' 2>/dev/null)
mb=$(awk -v b="${bytes:-0}" 'BEGIN { printf "%.1f", b / 1048576 }')
awk -v b="${bytes:-0}" 'BEGIN { exit !(b < 100 * 1048576) }' || bad+="image is ${mb} MB, over 100 MB; "
# Reported, not failed. The rubric's row is about the *language* package manager, and apk is what
# the Alpine base ships with. Saying so in the passing line is better than silently narrowing the
# check and letting the reader believe the image has no package manager at all.
apk=$(compose exec -T api sh -c 'command -v apk >/dev/null 2>&1 && echo "; note: apk is still present"' 2>/dev/null | tr -d '\r')
row 6 06 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
  "${bad:-$froms stages, digest-pinned base, no npm/npx/yarn, ${mb} MB$apk}"

# ---- row 7 (week 07): runtime hardening --------------------------------------------------------
bad=""
for s in $ALL_SERVICES; do
  c=$(cid "$s"); [ -n "$c" ] || { bad+="$s missing; "; continue; }
  read -r user ro mem pids logdrv < <(insp "$c" \
    '{{.Config.User}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}} {{.HostConfig.LogConfig.Type}}')
  case "$user" in ''|0|0:*|root*) bad+="$s runs as '${user:-root}'; " ;; esac
  [ "$ro" = true ]       || bad+="$s ReadonlyRootfs=$ro; "
  [ "${mem:-0}" -gt 0 ]  || bad+="$s has no memory limit; "
  [ "${pids:-0}" -gt 0 ] || bad+="$s has no PID limit; "
  insp "$c" '{{json .HostConfig.CapDrop}}' | grep -q '"ALL"'                  || bad+="$s CapDrop lacks ALL; "
  insp "$c" '{{json .HostConfig.SecurityOpt}}' | grep -q 'no-new-privileges:true' || bad+="$s lacks no-new-privileges; "
  insp "$c" '{{json .HostConfig.LogConfig.Config}}' | grep -q 'max-size'       || bad+="$s ($logdrv) has no log rotation; "
done
insp "$(cid api)" '{{if .State.Health}}yes{{end}}' | grep -q yes || bad+="api has no healthcheck; "
compose exec -T db test -f /run/secrets/db_password 2>/dev/null \
  || bad+="/run/secrets/db_password is missing in db; "
# The password must not be recoverable from the rendered configuration or any container's env.
pw=$(tr -d '\r\n' < "$HERE/secrets/db_password.txt" 2>/dev/null)
if [ -n "$pw" ]; then
  compose config 2>/dev/null | grep -qF "$pw" && bad+="the password appears in compose config; "
  for s in $APP_SERVICES db; do
    insp "$(cid $s)" '{{json .Config.Env}}' | grep -qF "$pw" && bad+="the password is in $s's environment; "
  done
fi
row 7 07 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
  "${bad:-6 services: non-root, read-only, no caps, no-new-privileges, mem+PID limits, rotated logs, API healthcheck, password from a file}"

# ---- row 8 (week 08): supply chain -------------------------------------------------------------
bad=""
compose config 2>/dev/null | grep -q 'image:.*@sha256:' || bad+="the resolved image is not a digest; "
raw=$(docker buildx imagetools inspect "$APP_IMAGE" --raw 2>/dev/null)
printf '%s' "$raw" | grep -q 'attestation-manifest' || bad+="no attestation manifest under this digest; "
printf '%s' "$raw" | grep -q 'image.index' || bad+="not an OCI index; "
if [ -f "$COSIGN_PUBKEY" ]; then
  docker run --rm --network host -v "$(dirname "$COSIGN_PUBKEY"):/k:ro" "$COSIGN_IMAGE" \
    verify --key "/k/$(basename "$COSIGN_PUBKEY")" --insecure-ignore-tlog=true \
    --allow-insecure-registry --allow-http-registry "$APP_IMAGE" >/dev/null 2>&1 \
    || bad+="cosign verify did not exit 0; "
else
  bad+="no public key at $COSIGN_PUBKEY; "
fi
row 8 08 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
  "${bad:-deployed by digest, attestations present, signature verifies}"

# ---- row 3 (week 03): persistence - last, because it cycles the stack --------------------------
if [ "${SKIP_RESTART:-0}" = 1 ]; then
  row 3 03 FAIL "skipped (SKIP_RESTART=1) - a skipped row is not a passing row"
else
  bad=""
  id=$(curl -s -X POST -H 'content-type: application/json' -d '{"text":"capstone row 3"}' "$BASE/jobs" \
    | sed -n 's/.*"id":"\?\([0-9]*\)"\?.*/\1/p')
  [ -n "$id" ] || bad+="could not post a job; "
  compose down >/dev/null 2>&1                       # no -v: the volumes must survive
  compose up -d --wait --wait-timeout 120 >/dev/null 2>&1 || bad+="the stack did not come back; "
  got=$(curl -s --max-time 5 "$BASE/jobs/$id" | sed -n 's/.*"text":"\([^"]*\)".*/\1/p')
  [ "$got" = "capstone row 3" ] || bad+="job $id read back as '${got:-nothing}' after a restart; "
  # A volume that survives `down` is half the row. The other half is being able to get the data out.
  dump="$HERE/.verify-dump.sql"
  compose exec -T db sh -c 'pg_dump -U jobs -d jobs --no-owner' > "$dump" 2>/dev/null
  grep -q 'CREATE TABLE' "$dump" 2>/dev/null || bad+="pg_dump produced no schema; "
  grep -q 'capstone row 3' "$dump" 2>/dev/null || bad+="the dump does not contain the job; "
  size=$(wc -c < "$dump" 2>/dev/null | tr -d ' ')
  rm -f "$dump"
  row 3 03 "$([ -z "$bad" ] && echo ok || echo FAIL)" \
    "${bad:-job $id survived down/up; pg_dump wrote $size bytes containing it}"
fi

echo
if [ "$fails" = 0 ]; then echo "  8 / 8 rows pass"; else echo "  $((8 - fails)) / 8 rows pass"; fi
exit "$([ "$fails" = 0 ] && echo 0 || echo 1)"
