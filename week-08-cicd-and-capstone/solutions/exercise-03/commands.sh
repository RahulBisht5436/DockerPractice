#!/usr/bin/env bash
# Exercise 3 - attestations, signing, and watching a signature fail.
#
# Signatures are made with a local key pair and NOT uploaded to the public Rekor transparency log
# (`--tlog-upload=false`). Rekor is append-only and public: a teaching exercise has no business
# writing hashes into it, and the keyless flow in part D is where the log genuinely matters.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
APP="$HERE/../../../week-07-production-and-security/exercises/app"
REGISTRY=127.0.0.1:5000
COSIGN=gcr.io/projectsigstore/cosign:v2.6.1
WORK="$HERE/.work"

cleanup() {
  DOCKER_CONFIG="$WORK/dockercfg" docker buildx rm w8builder >/dev/null 2>&1
  docker rm -f w8-registry >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/dockercfg" && printf '{}' > "$WORK/dockercfg/config.json"
chmod -R 777 "$WORK"
export DOCKER_CONFIG="$WORK/dockercfg"

# `--network host` so the container reaches a registry published on 127.0.0.1; `--allow-http-registry`
# because that registry speaks plain HTTP. Neither is acceptable against a real registry.
cosign() { docker run --rm --network host -e COSIGN_PASSWORD="" -w /w -v "$WORK:/w" "$COSIGN" "$@"; }
tags() { curl -s "http://$REGISTRY/v2/jobs/tags/list" | tr ',' '\n' | grep -oE '[a-z0-9.-]+\.sig|[0-9]+\.[0-9]+\.[0-9]+' | sed 's/^/      /'; }
index_digest() { docker buildx imagetools inspect "$1" --raw 2>/dev/null | sha256sum | awk '{ print "sha256:" $1 }'; }

docker rm -f w8-registry >/dev/null 2>&1
docker run -d --name w8-registry -p "$REGISTRY:5000" registry:3 >/dev/null
docker buildx rm w8builder >/dev/null 2>&1
docker buildx create --name w8builder --driver docker-container --driver-opt network=host \
  --buildkitd-flags '--allow-insecure-entitlement network.host' >/dev/null
docker buildx inspect --bootstrap w8builder >/dev/null 2>&1
docker image inspect week08-jobs:ci >/dev/null 2>&1 || docker build -q -t week08-jobs:ci "$APP" >/dev/null

echo "== A. attestations =="
bx() { docker buildx build --builder w8builder --push --output type=image,registry.insecure=true "$@" "$APP"; }
bx -t "$REGISTRY/jobs:plain" --provenance=false --sbom=false >"$WORK/b1.log" 2>&1 \
  || { echo "  build failed"; tail -4 "$WORK/b1.log"; }
bx -t "$REGISTRY/jobs:1.0.0" --sbom=true --provenance=mode=max >"$WORK/b2.log" 2>&1 \
  || { echo "  build failed"; tail -4 "$WORK/b2.log"; }
for tag in plain 1.0.0; do
  echo "  $REGISTRY/jobs:$tag"
  docker buildx imagetools inspect "$REGISTRY/jobs:$tag" --raw > "$WORK/raw.json"
  docker run --rm -v "$WORK:/w" week08-jobs:ci node -e '
    const m = require("/w/raw.json");
    console.log("    mediaType:", m.mediaType);
    if (!m.manifests) {
      console.log("    a single image manifest - there is no index, so nothing can ride along");
    } else {
      for (const x of m.manifests) {
        const p = `${x.platform.os}/${x.platform.architecture}`;
        const t = (x.annotations || {})["vnd.docker.reference.type"] || "the image itself";
        console.log(`    ${p.padEnd(18)} ${t}`);
      }
    }
  '
done
echo "  the base image, read out of the provenance:"
docker buildx imagetools inspect "$REGISTRY/jobs:1.0.0" --format '{{json .Provenance}}' > "$WORK/prov.json" 2>/dev/null
docker run --rm -v "$WORK:/w" week08-jobs:ci node -e '
  const d = (require("/w/prov.json").SLSA || {}).buildDefinition || {};
  for (const r of d.resolvedDependencies || []) {
    if (/node/.test(r.uri)) console.log("   ", r.uri.split("?")[0], Object.values(r.digest || {})[0]);
  }
'

echo
echo "== B. signing =="
DIGEST=$(index_digest "$REGISTRY/jobs:1.0.0")
echo "  tag 1.0.0 resolves to $DIGEST"
echo "  tags before signing:"; tags
cosign generate-key-pair >/dev/null 2>&1
echo "  key pair: $(ls "$WORK" | grep -c cosign) files ($(ls "$WORK" | grep cosign | tr '\n' ' '))"
cosign sign --yes --key /w/cosign.key --tlog-upload=false \
  --allow-insecure-registry --allow-http-registry "$REGISTRY/jobs@$DIGEST" >"$WORK/sign.log" 2>&1
echo "  sign by digest: exit $?"
echo "  tags after signing:"; tags

verify() {   # verify REF -> a one-line result
  cosign verify --key /w/cosign.pub --insecure-ignore-tlog=true \
    --allow-insecure-registry --allow-http-registry "$1" >"$WORK/v.log" 2>&1
  local code=$?
  printf '    %-62s exit %s  %s\n' "$1" "$code" \
    "$([ $code -eq 0 ] && echo 'signature valid' || grep -oiE 'no matching signatures|no signatures found[^"]*' "$WORK/v.log" | head -1)"
}
echo "  verification:"
verify "$REGISTRY/jobs@$DIGEST"
verify "$REGISTRY/jobs:1.0.0"
verify "$REGISTRY/jobs:plain"

echo
echo "== C. tampering =="
docker build -q -t week08-jobs:tampered -f "$HERE/Dockerfile.tampered" "$HERE" >/dev/null
docker tag week08-jobs:tampered "$REGISTRY/jobs:1.0.0"
docker push -q "$REGISTRY/jobs:1.0.0" >/dev/null 2>&1
NEW=$(index_digest "$REGISTRY/jobs:1.0.0")
echo "  the attacker pushed a different image to the same tag"
echo "    tag 1.0.0 now resolves to $NEW"
echo "    the signed digest was      $DIGEST"
echo "  verification after the swap:"
verify "$REGISTRY/jobs:1.0.0"
verify "$REGISTRY/jobs@$DIGEST"
echo "  and the old digest still serves the original image:"
docker run --rm --entrypoint sh "$REGISTRY/jobs@$DIGEST" -c 'ls -l /usr/local/bin/helper 2>&1 | head -1' 2>/dev/null \
  | sed 's/^/    original: /'
docker run --rm --entrypoint sh "$REGISTRY/jobs:1.0.0" -c 'ls -l /usr/local/bin/helper 2>&1 | head -1' 2>/dev/null \
  | sed 's/^/    tampered: /'
