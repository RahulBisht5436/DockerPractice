#!/usr/bin/env bash
# Exercise 2 - what a CI cache is actually worth.
#
# A CI runner starts empty every time. A `docker-container` builder plus `docker buildx prune -af`
# reproduces that locally, which is the only honest way to measure this: timing a build on a laptop
# whose daemon already has every layer measures nothing.
#
# Three runs per scenario and the median reported, because a single pair of numbers cannot tell an
# effect from variance - the lesson Week 07 exercise 2 learned the expensive way.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
APP="$HERE/../../../week-07-production-and-security/exercises/app"
REGISTRY=127.0.0.1:5000
CACHE="$REGISTRY/jobs:buildcache"
WORK="$HERE/.work"

cleanup() {
  DOCKER_CONFIG="$WORK/dockercfg" docker buildx rm w8builder >/dev/null 2>&1
  docker rm -f w8-registry >/dev/null 2>&1
  [ -f "$WORK/api.js.bak" ] && cp "$WORK/api.js.bak" "$APP/src/api.js"
  [ -f "$WORK/package.json.bak" ] && cp "$WORK/package.json.bak" "$APP/package.json"
  rm -rf "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/dockercfg" && printf '{}' > "$WORK/dockercfg/config.json"
export DOCKER_CONFIG="$WORK/dockercfg"      # see exercise 1: the credential helper, not the registry
cp "$APP/src/api.js" "$WORK/api.js.bak"
cp "$APP/package.json" "$WORK/package.json.bak"

docker rm -f w8-registry >/dev/null 2>&1
docker run -d --name w8-registry -p "$REGISTRY:5000" registry:3 >/dev/null
docker buildx rm w8builder >/dev/null 2>&1
docker buildx create --name w8builder --driver docker-container --driver-opt network=host \
  --buildkitd-flags '--allow-insecure-entitlement network.host' >/dev/null
docker buildx inspect --bootstrap w8builder >/dev/null 2>&1

bx() { docker buildx build --builder w8builder "$@" "$APP"; }
fresh_runner() { docker buildx prune --builder w8builder -af >/dev/null 2>&1; }
timed() {   # timed <build args...> -> seconds, to one decimal
  local s e
  s=$(date +%s.%N)
  bx "$@" >"$WORK/build.log" 2>&1 || { echo "BUILD FAILED"; tail -5 "$WORK/build.log" >&2; return 1; }
  e=$(date +%s.%N)
  awk -v s="$s" -v e="$e" 'BEGIN { printf "%.1f", e - s }'
}
median() { printf '%s\n' "$@" | sort -n | awk '{ a[NR] = $1 } END { print a[int((NR + 1) / 2)] }'; }
runs() {   # runs LABEL PREP_FN <build args...>
  local label=$1 prep=$2; shift 2
  local t out=()
  for _ in 1 2 3; do
    "$prep"
    t=$(timed "$@") || return 1
    out+=("$t")
  done
  printf '  %-44s %7s   (%s)\n' "$label" "$(median "${out[@]}")" "$(IFS=,; echo "${out[*]}")"
}
noop() { :; }

OUT=(--output type=cacheonly)
FROM=(--cache-from "type=registry,ref=$CACHE")
TO=(--cache-to "type=registry,ref=$CACHE,mode=max")

echo "== A. cold and warm, three runs each, median seconds =="
printf '  %-44s %7s   %s\n' scenario median 'all three'
runs "cold, no cache at all"            fresh_runner "${OUT[@]}"
bx "${OUT[@]}" "${TO[@]}" >/dev/null 2>&1          # populate the registry cache
runs "warm, --cache-from registry"      fresh_runner "${OUT[@]}" "${FROM[@]}"
runs "warm, nothing pruned (a laptop)"  noop        "${OUT[@]}" "${FROM[@]}"

echo
echo "== B. which steps the cache actually supplied =="
steps() {   # steps LOGFILE - one line per Dockerfile step, CACHED or ran
  awk '
    match($0, /^#([0-9]+) \[[^]]+\] /) {
      n = substr($0, 2, index($0, " ") - 2)
      if (!(n in desc)) { desc[n] = substr($0, index($0, " ") + 1) }
    }
    /^#[0-9]+ CACHED$/ { cached[substr($0, 2, index($0, " ") - 2)] = 1 }
    END {
      for (n = 1; n < 40; n++) if (n in desc) {
        gsub(/[ \t]+$/, "", desc[n])
        printf "    %-7s %s\n", (n in cached ? "CACHED" : "ran"), substr(desc[n], 1, 92)
      }
    }' "$1"
}
fresh_runner
bx "${OUT[@]}" "${FROM[@]}" --progress=plain >"$WORK/plain.log" 2>&1
steps "$WORK/plain.log"

echo
echo "== C. what a change costs, against a cache built from the previous source =="
# The cache in the registry was exported from the pristine source in part A and is NOT refreshed
# here. That is the whole point: this measures how much of yesterday's cache still applies to
# today's commit, which is what a CI run actually faces.
printf '  %-44s %7s   %s\n' scenario median 'all three'
printf '\n// exercise 2: a one-line source change\n' >> "$APP/src/api.js"
runs "warm, after editing src/api.js"   fresh_runner "${OUT[@]}" "${FROM[@]}"
fresh_runner
bx "${OUT[@]}" "${FROM[@]}" --progress=plain >"$WORK/src.log" 2>&1
cp "$WORK/api.js.bak" "$APP/src/api.js"

# package.json sits above the COPY of the source, so touching it invalidates `npm ci` as well.
# This is Week 02's layer ordering, measured in the currency CI actually bills in.
sed -i 's/"description": "/"description": "(exercise 2) /' "$APP/package.json"
grep -q '(exercise 2)' "$APP/package.json" || { echo "  the package.json edit failed"; exit 1; }
runs "warm, after editing package.json" fresh_runner "${OUT[@]}" "${FROM[@]}"
fresh_runner
bx "${OUT[@]}" "${FROM[@]}" --progress=plain >"$WORK/pkg.log" 2>&1
cp "$WORK/package.json.bak" "$APP/package.json"

echo "  after the src/api.js change:"
steps "$WORK/src.log" | sed 's/^ /  /'
echo "  after the package.json change:"
steps "$WORK/pkg.log" | sed 's/^ /  /'

echo
echo "== D. mode=min against mode=max =="
cache_size() {   # cache_size -> bytes of the cache manifest's layers, from the registry API
  curl -s -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' \
    "http://$REGISTRY/v2/jobs/manifests/buildcache" > "$WORK/cache.json"
  docker run --rm -v "$WORK:/w" week08-jobs:ci node -e '
    const m = require("/w/cache.json");
    const ls = m.layers || [];
    const total = ls.reduce((a, l) => a + (l.size || 0), 0);
    console.log(`${ls.length} blobs, ${(total / 1e6).toFixed(1)} MB`);
  ' 2>/dev/null || echo "(could not read)"
}
for mode in min max; do
  curl -s -X DELETE "http://$REGISTRY/v2/jobs/manifests/buildcache" >/dev/null 2>&1
  fresh_runner
  export_cost=$(timed "${OUT[@]}" --cache-to "type=registry,ref=$CACHE,mode=$mode")
  size=$(cache_size)
  fresh_runner
  warm=$(timed "${OUT[@]}" "${FROM[@]}")
  fresh_runner
  bx "${OUT[@]}" "${FROM[@]}" --progress=plain >"$WORK/mode.log" 2>&1
  printf '  mode=%-4s  export %5ss   warm %5ss   registry: %-22s cached steps: %s\n' \
    "$mode" "$export_cost" "$warm" "$size" "$(grep -cE '^#[0-9]+ CACHED$' "$WORK/mode.log")"
done
# Rebuild the cache as mode=max so part E measures the configuration anyone would actually use.
bx "${OUT[@]}" "${TO[@]}" >/dev/null 2>&1

echo
echo "== E. what --cache-to costs a build that was happening anyway =="
printf '  %-44s %7s   %s\n' scenario median 'all three'
runs "warm build, no --cache-to"        fresh_runner "${OUT[@]}" "${FROM[@]}"
runs "warm build, with --cache-to max"  fresh_runner "${OUT[@]}" "${FROM[@]}" "${TO[@]}"
