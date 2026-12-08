#!/usr/bin/env bash
# Exercise 3 - one Dockerfile, three targets: prove what each target contains, that the prod build
# skips the test stage, and that a failing test fails the test build.
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
APP="$HERE/../../exercises/node-app"
DF="$HERE/Dockerfile"
WORK="$HERE/.work"
trap 'rm -rf "$WORK"' EXIT

echo "== 1. build each target =="
for t in dev test; do docker build -q --target "$t" -t "week06-node:$t" -f "$DF" "$APP" >/dev/null; done
docker build --progress=plain -t week06-node:prod -f "$DF" "$APP" > "$HERE/.prod-build.log" 2>&1
echo "stages that ran in the default (prod) build: $(grep -oE '\[(base|deps-dev|deps-prod|dev|test|prod) ' "$HERE/.prod-build.log" | tr -d '[ ' | sort -u | tr '\n' ' ')"
echo "'npm test' in the prod build log: $(grep -c 'npm test' "$HERE/.prod-build.log" || true) lines"
rm -f "$HERE/.prod-build.log"
docker build -q --target prod -t week06-node:prod-explicit -f "$DF" "$APP" >/dev/null
# Compare layers, not image IDs: the provenance attestation records the target, so the IDs differ.
layers() { docker image inspect -f '{{json .RootFS.Layers}}' "$1"; }
echo "no --target builds the same layers as --target prod: $([ "$(layers week06-node:prod)" = "$(layers week06-node:prod-explicit)" ] && echo yes || echo no)"

echo "== 2. what each target contains =="
printf '  %-6s %-9s %-9s %-10s %-6s %s\n' target size packages supertest user command
for t in dev test prod; do
  img="week06-node:$t"
  size=$(docker image inspect "$img" --format '{{.Size}}' | awk '{ printf "%.1fMB", $1 / 1000000 }')
  pkgs=$(docker run --rm --entrypoint sh "$img" -c 'ls node_modules | wc -l')
  st=$(docker run --rm --entrypoint node "$img" -e "require.resolve('supertest')" >/dev/null 2>&1 && echo present || echo absent)
  u=$(docker image inspect "$img" --format '{{.Config.User}}'); cmd=$(docker image inspect "$img" --format '{{json .Config.Cmd}}')
  printf '  %-6s %-9s %-9s %-10s %-6s %s\n' "$t" "$size" "$pkgs" "$st" "${u:-root}" "$cmd"
done
echo "prod: require('supertest') -> $(docker run --rm --entrypoint node week06-node:prod -e "require('supertest')" 2>&1 | grep -oE "Cannot find module '[^']+'" | head -1)"
echo "prod: test files present -> $(docker run --rm --entrypoint sh week06-node:prod -c 'ls test 2>/dev/null || echo none')"

echo "== 3. the test target is a gate =="
echo "rebuild test with unchanged inputs: $(docker build --progress=plain --target test -f "$DF" "$APP" 2>&1 | grep -E 'RUN npm test' -A1 | grep -oE 'CACHED|DONE [0-9.]+s' | head -1)"
echo "rebuild with --no-cache-filter test: $(docker build --progress=plain --no-cache-filter test --target test -f "$DF" "$APP" 2>&1 | grep -oE '(pass|fail) [0-9]+$' | tr '\n' ' ')"
rm -rf "$WORK" && mkdir -p "$WORK" && cp -r "$APP/." "$WORK/"
cat > "$WORK/test/broken.test.js" <<'EOF'
'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
test('a deliberately failing test', () => { assert.equal(1 + 1, 3); });
EOF
set +e
docker build --progress=plain --target test -t week06-node:test-broken -f "$DF" "$WORK" > "$WORK/build.log" 2>&1
rc=$?
set -e
echo "with a failing test: build exit code $rc; $(grep -oE '(pass|fail) [0-9]+$' "$WORK/build.log" | tr '\n' ' ')"
echo "  $(grep -oE 'ERROR: failed to (solve|build).*' "$WORK/build.log" | head -1 | cut -c1-140)"
echo "  image week06-node:test-broken exists: $(docker image inspect week06-node:test-broken >/dev/null 2>&1 && echo yes || echo no)"
echo "the prod build from the same broken context still succeeds: $(docker build -q -t week06-node:prod-from-broken -f "$DF" "$WORK" >/dev/null 2>&1 && echo yes || echo no)"
docker image rm week06-node:prod-explicit week06-node:prod-from-broken >/dev/null 2>&1 || true
