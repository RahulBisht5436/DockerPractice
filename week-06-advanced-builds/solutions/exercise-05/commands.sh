#!/usr/bin/env bash
# Exercise 5 - multi-arch: a local registry, a docker-container builder, emulated versus
# cross-compiled build times, the manifest list, and running each platform's image.
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
EX="$HERE/../../exercises"
APP="$EX/go-app"
EMU="$EX/05-multiarch/Dockerfile.emulated"
CROSS="$HERE/Dockerfile.cross"
BUILDER=w6-multiarch
REG=localhost:5000
RUNS="${RUNS:-2}"

cleanup() {
  docker rm -f w6-registry >/dev/null 2>&1 || true
  docker buildx rm "$BUILDER" >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup

# A registry on the loopback interface only. BuildKit and the engine both allow plain HTTP to localhost.
docker run -d --name w6-registry -p 127.0.0.1:5000:5000 registry:3 >/dev/null
# The default "docker" driver cannot build a multi-platform image without the containerd image
# store, and cannot push one in a single step; a docker-container builder can. network=host lets it
# reach the registry on localhost.
docker buildx create --name "$BUILDER" --driver docker-container --driver-opt network=host --bootstrap >/dev/null 2>&1
echo "builder platforms: $(docker buildx inspect "$BUILDER" | sed -nE 's/^Platforms: *//p' | head -1)"

now_ms() { date +%s%3N; }
build() {   # build DOCKERFILE PLATFORM -> ms, with the build cache disabled but base images present
  local start; start=$(now_ms)
  docker buildx build --builder "$BUILDER" --no-cache --platform "$2" -o type=cacheonly -f "$1" "$APP" >/dev/null 2>&1
  echo $(( $(now_ms) - start ))
}

# Warm-up: pull every base image for both platforms, so the timings measure compiling, not downloading.
for df in "$EMU" "$CROSS"; do
  docker buildx build --builder "$BUILDER" --platform linux/amd64,linux/arm64 -o type=cacheonly -f "$df" "$APP" >/dev/null 2>&1
done

echo "== build time, cache disabled ($RUNS runs each, ms) =="
for df in "$EMU" "$CROSS"; do
  for p in linux/amd64 linux/arm64; do
    t=(); for _ in $(seq 1 "$RUNS"); do t+=("$(build "$df" "$p")"); done
    printf '  %-20s %-12s %s\n' "$(basename "$df")" "$p" "${t[*]}"
  done
done

echo "== push both platforms, then inspect the manifest list =="
docker buildx build --builder "$BUILDER" --platform linux/amd64,linux/arm64 \
  -t "$REG/week06-hello:1.0" --push -f "$CROSS" "$APP" >/dev/null 2>&1
docker buildx imagetools inspect "$REG/week06-hello:1.0" | sed 's/^/  /'
echo "  manifest media type: $(docker buildx imagetools inspect "$REG/week06-hello:1.0" --raw | grep -oE '"mediaType": *"[^"]+"' | head -1)"

echo "== run each platform from the registry =="
for p in linux/amd64 linux/arm64; do
  docker rm -f w6-arch >/dev/null 2>&1 || true
  docker run -d --name w6-arch --platform "$p" --pull always -p 127.0.0.1:18650:8080 "$REG/week06-hello:1.0" >/dev/null 2>&1
  for _ in $(seq 1 50); do curl -sf -m 1 http://127.0.0.1:18650/health >/dev/null 2>&1 && break; sleep 0.2; done
  echo "  $p -> $(curl -s http://127.0.0.1:18650/ | grep -oE '"arch":"[^"]+"')"
  docker rm -f w6-arch >/dev/null 2>&1
done
docker image rm "$REG/week06-hello:1.0" >/dev/null 2>&1 || true
