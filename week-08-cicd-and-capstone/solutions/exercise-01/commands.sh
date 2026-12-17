#!/usr/bin/env bash
# Exercise 1 - the five gates of a pipeline, each run and each made to fail.
#
# Everything here is a plain command. That is deliberate: a gate you can only exercise by pushing to
# main is a gate you do not understand. The workflow in build-test-scan-push.yml wraps these.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
W8="$HERE/../.."
APP="$HERE/../../../week-07-production-and-security/exercises/app"
REGISTRY=127.0.0.1:5000
TRIVY=aquasec/trivy:0.77.0
HADOLINT=hadolint/hadolint:v2.14.0-alpine
SCAN="$HERE/.scan"

cleanup() { rm -rf "$SCAN"; docker rm -f w8-registry >/dev/null 2>&1; }
trap cleanup EXIT
mkdir -p "$SCAN"

# An empty Docker config directory, for the whole script. Docker Desktop's config names a
# credential helper, and when the helper misbehaves every build dies with
# `error getting credentials` - including builds that only pull public images and push to
# 127.0.0.1. Nothing here needs authentication, so the fix is to leave no helper to ask.
mkdir -p "$SCAN/dockercfg" && printf '{}' > "$SCAN/dockercfg/config.json"
export DOCKER_CONFIG="$SCAN/dockercfg"

hadolint() { docker run --rm -i -v "$W8/exercises/pipeline/.hadolint.yaml:/.hadolint.yaml:ro" "$HADOLINT" \
  hadolint --config /.hadolint.yaml --no-color --format tty -; }
trivy() { docker run --rm -v w6-trivy-cache:/root/.cache -v "$SCAN:/scan" "$TRIVY" "$@"; }

echo "== A. the lint gate =="
echo "  Dockerfile.messy:"
hadolint < "$W8/exercises/01-pipeline/Dockerfile.messy" 2>&1 | sed 's/^/    /'
hadolint < "$W8/exercises/01-pipeline/Dockerfile.messy" >/dev/null 2>&1
echo "    exit code: $?"
echo "  what the configuration changed (same file, no --config):"
docker run --rm -i "$HADOLINT" hadolint --no-color --format tty - \
  < "$W8/exercises/01-pipeline/Dockerfile.messy" 2>&1 | grep DL3007 | sed 's/^/    /'
echo "  the real Dockerfile (week07-jobs):"
hadolint < "$APP/Dockerfile" 2>&1 | sed 's/^/    /'
hadolint < "$APP/Dockerfile" >/dev/null 2>&1
echo "    exit code: $?"
MESSY="$W8/exercises/01-pipeline/Dockerfile.messy"
hadolint < "$MESSY" > "$SCAN/messy.txt" 2>&1
echo "  what is in the file, against what the linter said about it:"
printf '    %-46s %-10s %s\n' problem 'in file' 'findings'
probe() { printf '    %-46s %-10s %s\n' "$1" "$2" "$(grep -ci "$3" "$SCAN/messy.txt")"; }
probe "no USER instruction, so the image runs as root" \
  "$(grep -c '^USER' "$MESSY") USER lines" 'DL3002\|root'
probe "a registry token baked into ENV" \
  "$(grep -c 'NPM_TOKEN' "$MESSY") line" 'token\|secret\|credential'
probe "COPY . . with no .dockerignore in the context" \
  "$([ -f "$APP/.dockerignore" ] && echo present || echo absent)" 'dockerignore'

echo
echo "== B. the test gate =="
docker build -q -t week08-jobs:ci "$APP" >/dev/null
echo "  against the real image:"
start=$(date +%s)
bash "$W8/exercises/pipeline/smoke-test.sh" week08-jobs:ci 2>&1 | sed 's/^/    /'
good_exit=${PIPESTATUS[0]}
echo "    exit code: $good_exit, took $(( $(date +%s) - start )) s"
echo "  against an image with USER node reverted:"
docker build -q -t week08-jobs:root -f "$HERE/Dockerfile.root" "$HERE" >/dev/null
bash "$W8/exercises/pipeline/smoke-test.sh" week08-jobs:root 2>&1 | grep -E 'FAIL|passed' | sed 's/^/    /'
bash "$W8/exercises/pipeline/smoke-test.sh" week08-jobs:root >/dev/null 2>&1
echo "    exit code: $?"

echo
echo "== C. the scan gate =="
gate() {   # gate IMAGE [extra flags]
  local img=$1; shift
  docker save -o "$SCAN/img.tar" "$img"
  local counts
  counts=$(trivy image --quiet --skip-db-update --input /scan/img.tar --scanners vuln \
    --severity HIGH,CRITICAL "$@" --format template \
    --template '{{range .}}{{range .Vulnerabilities}}{{.Severity}} {{end}}{{end}}' \
    | tr ' ' '\n' | grep . | sort | uniq -c | awk '{ printf "%s=%s ", $2, $1 }')
  trivy image --quiet --skip-db-update --input /scan/img.tar --scanners vuln \
    --severity HIGH,CRITICAL "$@" --exit-code 1 --format template --template '' >/dev/null 2>&1
  printf '  %-24s %-14s %-24s exit %s\n' "$img" "${*:-(no flags)}" "${counts:-none}" "$?"
}
docker run --rm -v w6-trivy-cache:/root/.cache "$TRIVY" image --download-db-only --quiet
gate week08-jobs:ci
gate week08-jobs:ci --ignore-unfixed
gate week06-node:before
gate week06-node:before --ignore-unfixed

echo
echo "== D. the push gate =="
docker run -d --name w8-registry -p "$REGISTRY:5000" registry:3 >/dev/null 2>&1
sleep 2
SHA=$(git -C "$HERE" rev-parse --short HEAD 2>/dev/null || echo nogit)
# Two digests, not one. `docker push` reports the digest of the OCI *index*, which is what a tag
# resolves to; inside it sits the image manifest, which is what actually describes the filesystem.
# They behave differently on a rebuild, and this is where you find that out.
push_digests() {   # push_digests TAG -> "<index> <image manifest> <attestation manifest>"
  docker tag week08-jobs:ci "$REGISTRY/jobs:$1"
  docker push -q "$REGISTRY/jobs:$1" >/dev/null 2>&1
  docker buildx imagetools inspect "$REGISTRY/jobs:$1" --raw > "$SCAN/raw.json" 2>/dev/null
  echo "sha256:$(sha256sum < "$SCAN/raw.json" | awk '{ print $1 }') $(
    docker run --rm -v "$SCAN:/scan" week08-jobs:ci node -e '
      const ms = require("/scan/raw.json").manifests || [];
      const pick = (want) => {
        const m = ms.find((m) => (m.platform.os === "unknown") === want);
        return m ? m.digest : "(none)";
      };
      console.log(pick(false), pick(true));
    ')"
}
first=""
show() {   # show LABEL TAG
  local idx img att
  read -r idx img att <<<"$(push_digests "$2")"
  echo "  $1"
  if [ -z "$first" ]; then first="$idx $img $att"; fi
  read -r f_idx f_img f_att <<<"$first"
  printf '    %-22s %s%s\n' "index:"       "$idx" "$([ "$idx" = "$f_idx" ] && echo '' || echo '   DIFFERENT')"
  printf '    %-22s %s%s\n' "image manifest:" "$img" "$([ "$img" = "$f_img" ] && echo '' || echo '   DIFFERENT')"
  printf '    %-22s %s%s\n' "attestation manifest:" "$att" "$([ "$att" = "$f_att" ] && echo '' || echo '   DIFFERENT')"
}
show "pushed as sha-$SHA" "sha-$SHA"

docker build -q -t week08-jobs:ci "$APP" >/dev/null
show "rebuilt with no source change (compared with the first push)" rebuild-unchanged

# A source change must produce a different image manifest. If it does not, the pipeline is shipping
# stale content under a fresh tag - the failure that makes "but it worked in CI" unanswerable.
cp "$APP/src/message.js" "$SCAN/message.js.bak"
printf '\n// touched by exercise 1\n' >> "$APP/src/message.js"
docker build -q -t week08-jobs:ci "$APP" >/dev/null
show "rebuilt after changing src/message.js" rebuild-changed
cp "$SCAN/message.js.bak" "$APP/src/message.js"
docker build -q -t week08-jobs:ci "$APP" >/dev/null
echo "  what the registry holds:"
curl -s "http://$REGISTRY/v2/jobs/tags/list" | sed 's/^/    /'
