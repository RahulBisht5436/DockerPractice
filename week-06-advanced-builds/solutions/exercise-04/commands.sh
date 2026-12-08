#!/usr/bin/env bash
# Exercise 4 - cache mounts: dependency install time after a lockfile change, with and without a
# BuildKit cache mount, for a small and a heavy dependency tree; then prove the cache is real, and
# show what --no-cache does to it. Needs internet access (npm registry).
set -euo pipefail
export MSYS_NO_PATHCONV=1
EX="$(cd "$(dirname "$0")/../../exercises/04-cache" && pwd)"
SOL=../../solutions/exercise-04
cd "$EX"
RUNS="${RUNS:-6}"

for set in small heavy; do
  echo "== $set dependency tree =="
  SET=$set ./measure-install.sh Dockerfile.nocache "$RUNS"
  SET=$set ./measure-install.sh "$SOL/Dockerfile.cache" "$RUNS"
  SET=$set ./measure-install.sh "$SOL/Dockerfile.cache-revalidate" "$RUNS"
done

WORK="$({ pwd -W 2>/dev/null || pwd; })/offline-work"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$WORK" && mkdir -p "$WORK"

echo "== proof the cache mount is real: install the heavy tree with NO network =="
cp heavy/a/package.json heavy/a/package-lock.json "$WORK/"
for mount in "--mount=type=cache,target=/root/.npm,sharing=locked" ""; do
  label=$([ -n "$mount" ] && echo "with the cache mount" || echo "without it")
  sed -i "s/\"description\": \"[^\"]*\"/\"description\": \"offline $RANDOM$RANDOM\"/" "$WORK/package.json"
  result=$(printf 'FROM node:24-alpine\nWORKDIR /app\nCOPY package.json package-lock.json ./\nRUN --network=none %s npm ci --omit=dev --offline --no-audit --no-fund\n' "$mount" \
    | docker build --progress=plain -f - "$WORK" 2>&1 | grep -oE 'added [0-9]+ packages in [0-9.]+m?s|code E[A-Z]+' | head -1 || true)
  echo "  $label: ${result:-failed}"
done

echo "== what --no-cache does to a cache mount =="
probe() {
  printf 'FROM alpine:3.22\nRUN --mount=type=cache,id=w6-demo,target=/cache sh -c "%s"\n' "$1" \
    | docker build --progress=plain ${2:-} -f - "$WORK" 2>&1 | grep -E '^#[0-9]+ [0-9.]+ ' | sed -E 's/^#[0-9]+ [0-9.]+ /  /' | tail -1
}
echo "  write 5 MB:";                 probe "dd if=/dev/zero of=/cache/blob bs=1M count=5 2>/dev/null; du -sh /cache"
echo "  read, next build:";           probe "echo next >/dev/null; du -sh /cache"
echo "  read, with --no-cache:";      probe "echo nocache >/dev/null; du -sh /cache" --no-cache
echo "  read, next normal build:";    probe "echo after >/dev/null; du -sh /cache"

echo "== cache mounts on this builder =="
docker buildx du --verbose 2>/dev/null | awk '/^ID:/ {id=$2} /^Type:/ {t=$2} /^Size:/ {s=$2} /^Description:/ {sub(/^Description: */, ""); d=$0} /^$/ {if (t=="exec.cachemount") print "  " s "  " d; t=""}' || true
