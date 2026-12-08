#!/usr/bin/env bash
# Times the dependency stage after a lockfile change, for one Dockerfile.
#   ./measure-install.sh Dockerfile.nocache [runs]
#   ./measure-install.sh Dockerfile.cache   [runs]
#   SET=heavy ./measure-install.sh ...       use heavy/ (259 packages) instead of the app's 83
# Each run switches between lockfile A and lockfile B (B adds one dependency) and changes the
# "description" field of package.json, so the COPY of the manifests misses the layer cache on every
# run, exactly as a real dependency change would. No --no-cache flags: they also empty cache mounts.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"
DOCKERFILE="${1:?usage: $0 DOCKERFILE [runs]}"
RUNS="${2:-4}"
[ -f "$DOCKERFILE" ] || { echo "no such Dockerfile: $DOCKERFILE" >&2; exit 2; }
case "${SET:-small}" in
  small) LOCK_A=../node-app; LOCK_B=variant-b ;;
  heavy) LOCK_A=heavy/a;     LOCK_B=heavy/b ;;
  *) echo "SET must be small or heavy" >&2; exit 2 ;;
esac
WORK="$({ pwd -W 2>/dev/null || pwd; })/workdir"   # C:/... under Git Bash, for docker.exe
TAG="week06-cache:$(basename "$DOCKERFILE" | tr -c 'a-zA-Z0-9\n' '-')"

now_ms() { date +%s%3N; }
use_lock() {
  cp "$1/package.json" "$1/package-lock.json" "$WORK/"
  sed -i "s/\"description\": \"[^\"]*\"/\"description\": \"measure run $RANDOM$RANDOM\"/" "$WORK/package.json"
}
rm -rf "$WORK" && mkdir -p "$WORK" && cp -r ../node-app/. "$WORK/"
trap 'rm -rf "$WORK"' EXIT

# Warm-up build: base images pulled, every other layer cached.
use_lock "$LOCK_A"
docker build -q -t "$TAG" -f "$DOCKERFILE" "$WORK" >/dev/null

results=()
for i in $(seq 1 "$RUNS"); do
  if [ $((i % 2)) -eq 1 ]; then use_lock "$LOCK_B"; else use_lock "$LOCK_A"; fi
  start=$(now_ms)
  docker build -q -t "$TAG" -f "$DOCKERFILE" "$WORK" >/dev/null
  results+=("$(( $(now_ms) - start ))")
done

echo "$DOCKERFILE (${SET:-small}): ${results[*]} (ms)"
echo "  image size: $(docker image inspect "$TAG" --format '{{.Size}}' | awk '{ printf "%.1f MB", $1 / 1000000 }')"
echo "  npm cache inside the image: [$(docker run --rm --user root --entrypoint sh "$TAG" -c 'ls -d /root/.npm /home/node/.npm 2>/dev/null | tr "\n" " "; true')]"
