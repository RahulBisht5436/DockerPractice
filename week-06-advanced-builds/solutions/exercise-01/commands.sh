#!/usr/bin/env bash
# Exercise 1 - shrink it: build five variants of the same app and measure compressed size, layers,
# what tooling ships, and vulnerability findings (Trivy, run as a container on a `docker save` tarball,
# so the Docker socket is never mounted into the scanner).
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
APP="$HERE/../../exercises/node-app"
SCAN="$HERE/.scan"
TRIVY=aquasec/trivy:0.77.0
PORT=18610

cleanup() { docker rm -f w6-node >/dev/null 2>&1 || true; rm -rf "$SCAN"; }
trap cleanup EXIT
mkdir -p "$SCAN"

docker build -q -t week06-node:before -f "$APP/Dockerfile" "$APP" >/dev/null
sed 's|^FROM node:20.18-alpine|FROM node:24-alpine|' "$APP/Dockerfile" | docker build -q -t week06-node:bump -f - "$APP" >/dev/null
for v in alpine alpine-no-npm distroless minimal; do
  docker build -q -t "week06-node:$v" -f "$HERE/Dockerfile.$v" "$APP" >/dev/null
done

works() {
  docker rm -f w6-node >/dev/null 2>&1 || true
  docker run -d --name w6-node -p "127.0.0.1:$PORT:3000" "$1" >/dev/null
  for _ in $(seq 1 50); do curl -sf -m 1 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && { echo yes; return; }; sleep 0.2; done
  echo NO
}
has() { local tool=$1 img=$2; shift 2; docker run --rm --entrypoint "$tool" "$img" "$@" >/dev/null 2>&1 && echo yes || echo no; }
user() { local u; u=$(docker image inspect "$1" --format '{{.Config.User}}'); echo "${u:-root}"; }
scan() {   # scan IMAGE [extra trivy flags] -> "CRITICAL=n HIGH=n ..." (empty when nothing is found)
  local img=$1; shift
  docker run --rm -v w6-trivy-cache:/root/.cache -v "$SCAN:/scan" "$TRIVY" image --quiet --skip-db-update \
    --input /scan/img.tar --scanners vuln "$@" \
    --format template --template '{{range .}}{{range .Vulnerabilities}}{{.Severity}} {{end}}{{end}}' \
    | tr ' ' '\n' | grep . | sort | uniq -c | awk '{ printf "%s=%s ", $2, $1 }' || true
}
cves() {
  docker save -o "$SCAN/img.tar" "$1"
  local all fixable
  all=$(scan "$1"); fixable=$(scan "$1" --ignore-unfixed)
  echo "all: ${all:-none} | fixable: ${fixable:-none}"
}

docker run --rm -v w6-trivy-cache:/root/.cache "$TRIVY" image --download-db-only --quiet

printf '%-14s %-9s %-7s %-6s %-4s %-4s %-6s %s\n' variant size layers works sh npm user findings
for v in before bump alpine alpine-no-npm distroless minimal; do
  img="week06-node:$v"
  size=$(docker image inspect "$img" --format '{{.Size}}' | awk '{ printf "%.1fMB", $1 / 1000000 }')
  layers=$(docker image inspect "$img" --format '{{len .RootFS.Layers}}')
  printf '%-14s %-9s %-7s %-6s %-4s %-4s %-6s %s\n' "$v" "$size" "$layers" "$(works "$img")" \
    "$(has sh "$img" -c true)" "$(has npm "$img" --version)" "$(user "$img")" "$(cves "$img")"
done
docker rm -f w6-node >/dev/null 2>&1 || true

echo "where the findings are:"
for v in before alpine distroless; do
  docker save -o "$SCAN/img.tar" "week06-node:$v"
  docker run --rm -v w6-trivy-cache:/root/.cache -v "$SCAN:/scan" "$TRIVY" image --quiet --skip-db-update \
    --input /scan/img.tar --scanners vuln --format template \
    --template '{{range .}}{{$t := .Type}}{{range .Vulnerabilities}}{{$t}} {{if .PkgPath}}{{.PkgPath}}{{else}}(os package){{end}}{{"\n"}}{{end}}{{end}}' \
    | sed -E 's|/node_modules/([^/]+)/.*|/node_modules/\1|; s|^(node-pkg) (usr/local/lib/node_modules/npm).*|\1 \2 (npm bundled deps)|' \
    | sort | uniq -c | sort -rn | head -4 | sed "s/^/  $v: /"
done

echo "base images, for reference:"
for b in node:20.18-alpine node:24-alpine gcr.io/distroless/nodejs24-debian12:nonroot; do
  printf '  %-45s %s\n' "$b" "$(docker image inspect "$b" --format '{{.Size}}' | awk '{ printf "%.1fMB", $1 / 1000000 }')"
done
