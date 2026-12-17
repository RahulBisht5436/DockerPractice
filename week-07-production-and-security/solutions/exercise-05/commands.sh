#!/usr/bin/env bash
# Exercise 5 - scan, SBOM and triage.
#
# Trivy runs as a container against a `docker save` tarball, so the scanner never gets the Docker
# socket (exercise 1, part E). Its vulnerability database lives in the `w6-trivy-cache` volume that
# Week 06 created, so repeated runs do not re-download it.
set -uo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"
W7="$HERE/../.."
W6="$HERE/../../../week-06-advanced-builds"
SCAN="$HERE/.scan"
TRIVY=aquasec/trivy:0.77.0
REGISTRY=127.0.0.1:5000

cleanup() {
  docker rm -f w7-registry >/dev/null 2>&1
  DOCKER_CONFIG="$SCAN/dockercfg" docker buildx rm w7builder >/dev/null 2>&1
  rm -rf "$SCAN"
}
trap cleanup EXIT
mkdir -p "$SCAN"

trivy() { docker run --rm -v w6-trivy-cache:/root/.cache -v "$SCAN:/scan" "$TRIVY" "$@"; }
node_in_image() { docker run --rm -v "$SCAN:/scan" week07-jobs:1.0 node -e "$1"; }
ensure() {   # ensure IMAGE DOCKERFILE CONTEXT
  docker image inspect "$1" >/dev/null 2>&1 && return
  echo "  building $1 ..." >&2
  docker build -q -t "$1" -f "$2" "$3" >/dev/null
}

ensure week07-jobs:1.0       "$W7/exercises/app/Dockerfile"              "$W7/exercises/app"
ensure week06-node:before    "$W6/exercises/node-app/Dockerfile"         "$W6/exercises/node-app"
ensure week06-node:alpine    "$W6/solutions/exercise-01/Dockerfile.alpine" "$W6/exercises/node-app"
ensure week06-hello:scratch  "$W6/solutions/exercise-02/Dockerfile"      "$W6/exercises/go-app"
docker run --rm -v w6-trivy-cache:/root/.cache "$TRIVY" image --download-db-only --quiet

# Both helpers render one severity word per finding and tally them, so a scan of an image and a scan
# of an SBOM come back in the same shape and can be compared directly.
SEVERITIES='{{range .}}{{range .Vulnerabilities}}{{.Severity}} {{end}}{{end}}'
tally() { tr ' ' '\n' | grep . | sort | uniq -c | awk '{ printf "%s=%s ", $2, $1 }' | grep . || echo none; }
counts() {   # counts [extra trivy flags] -> "CRITICAL=n HIGH=n" over /scan/img.tar
  trivy image --quiet --skip-db-update --input /scan/img.tar --scanners vuln --severity HIGH,CRITICAL "$@" \
    --format template --template "$SEVERITIES" | tally
}
sbom_counts() {   # sbom_counts PATH-IN-SCAN
  trivy sbom --quiet --skip-db-update "$1" --severity HIGH,CRITICAL \
    --format template --template "$SEVERITIES" | tally
}

echo "== A. HIGH and CRITICAL per image =="
printf '  %-22s %9s  %-24s %s\n' image size all fixable
for img in week07-jobs:1.0 week06-node:before week06-node:alpine week06-hello:scratch; do
  docker save -o "$SCAN/img.tar" "$img"
  all=$(counts); fixable=$(counts --ignore-unfixed)
  printf '  %-22s %9s  %-24s %s\n' "$img" \
    "$(docker image inspect "$img" --format '{{.Size}}' | awk '{ printf "%.1fMB", $1 / 1000000 }')" \
    "$all" "$fixable"
done

echo
echo "== B. a CycloneDX SBOM for week07-jobs:1.0 =="
docker save -o "$SCAN/img.tar" week07-jobs:1.0
trivy image --quiet --skip-db-update --input /scan/img.tar --format cyclonedx --output /scan/jobs.cdx.json >/dev/null
mkdir -p "$HERE/sbom" && cp "$SCAN/jobs.cdx.json" "$HERE/sbom/week07-jobs.cdx.json"
node_in_image '
const b = require("/scan/jobs.cdx.json");
const c = b.components || [];
console.log("  components:", c.length);
const types = {}; for (const x of c) types[x.type] = (types[x.type] || 0) + 1;
console.log("  by type:   ", JSON.stringify(types));
for (const name of ["pg", "pino", "redis"]) {
  const hit = c.find((x) => x.name === name);
  console.log(`  ${name.padEnd(10)}`, hit ? `${hit.version}  ${hit.purl}` : "NOT FOUND");
}
const node = c.filter((x) => /^node(js)?$/i.test(x.name) || /pkg:generic\/node/.test(x.purl || ""));
console.log("  the Node.js runtime itself:", node.length ? node.map((x) => `${x.name}@${x.version} (${x.purl})`).join(", ") : "NOT LISTED");
const alpine = c.filter((x) => /alpine/i.test(x.purl || "")).length;
console.log("  alpine OS packages:", alpine);
'

echo
echo "== C. scanning the SBOM instead of the image =="
# week06-node:before, because comparing two zero-finding scans proves nothing.
docker save -o "$SCAN/img.tar" week06-node:before
trivy image --quiet --skip-db-update --input /scan/img.tar --format cyclonedx --output /scan/before.cdx.json >/dev/null
echo "  image: $(counts)"
echo "  sbom:  $(sbom_counts /scan/before.cdx.json)"
echo "  sbom size: $(wc -c < "$SCAN/before.cdx.json") bytes, image tarball: $(wc -c < "$SCAN/img.tar") bytes"

echo
echo "== D. BuildKit's own SBOM and provenance attestations =="
docker run -d --name w7-registry -p "$REGISTRY:5000" registry:3 >/dev/null 2>&1
# A buildx builder reads ~/.docker/config.json to resolve the digest-pinned base image. On Docker
# Desktop that file names a credential helper, and when the helper misbehaves every build dies with
# `error getting credentials` - including builds that only touch a local registry. An empty config
# directory means no helper to ask, and 127.0.0.1 is insecure-by-default so nothing needs auth.
mkdir -p "$SCAN/dockercfg" && printf '{}' > "$SCAN/dockercfg/config.json"
bx() { DOCKER_CONFIG="$SCAN/dockercfg" docker buildx "$@"; }
# The default `docker` driver cannot write attestations; only `docker-container` can.
bx create --name w7builder --driver docker-container \
  --driver-opt network=host --buildkitd-flags '--allow-insecure-entitlement network.host' >/dev/null 2>&1
if ! bx inspect --bootstrap w7builder >"$SCAN/boot.log" 2>&1; then
  echo "  builder failed to boot:"; tail -4 "$SCAN/boot.log" | sed 's/^/    /'
elif bx build --builder w7builder --sbom=true --provenance=mode=max \
     -t "$REGISTRY/week07-jobs:1.0" --push --output type=image,registry.insecure=true \
     "$W7/exercises/app" >"$SCAN/buildx.log" 2>&1; then
  echo "  what the registry now holds under one tag:"
  bx imagetools inspect "$REGISTRY/week07-jobs:1.0" --raw > "$SCAN/index.json"
  node_in_image '
  for (const m of require("/scan/index.json").manifests) {
    const p = m.platform || {};
    console.log("   ", `${p.os || "?"}/${p.architecture || "?"}`.padEnd(16),
      (m.annotations && m.annotations["vnd.docker.reference.type"]) || "the image itself");
  }
  '
  bx imagetools inspect "$REGISTRY/week07-jobs:1.0" --format '{{json .SBOM}}' > "$SCAN/attested.json"
  bx imagetools inspect "$REGISTRY/week07-jobs:1.0" --format '{{json .Provenance}}' > "$SCAN/prov.json"
  node_in_image '
  const spdx = require("/scan/attested.json").SPDX || {};
  console.log("  SBOM attestation");
  console.log("    format:    ", spdx.spdxVersion, "(SPDX, not CycloneDX - BuildKit does not ask)");
  console.log("    generated: ", (spdx.creationInfo.creators || []).join(", "));
  console.log("    packages:  ", (spdx.packages || []).length, "vs 56 components in the Trivy SBOM above");
  const slsa = require("/scan/prov.json").SLSA || {};
  const def = slsa.buildDefinition || {}, run = slsa.runDetails || {};
  console.log("  provenance attestation");
  console.log("    predicate: ", slsa._type || "none");
  console.log("    buildType: ", def.buildType);
  console.log("    builder:   ", (run.builder || {}).id || "(empty - no CI identity to claim)");
  for (const d of def.resolvedDependencies || []) {
    console.log("    input:     ", d.uri, Object.values(d.digest || {})[0]);
  }
  '
else
  echo "  attestation build failed:"; tail -4 "$SCAN/buildx.log" | sed 's/^/    /'
fi

echo
echo "== E. the findings to triage: week06-node:before =="
# Rolled up per package, because that is the unit a decision is made about: every CVE in npm's
# bundled `tar` has the same answer, and reading 64 rows one at a time hides that.
docker save -o "$SCAN/img.tar" week06-node:before
trivy image --quiet --skip-db-update --input /scan/img.tar --scanners vuln --severity HIGH,CRITICAL \
  --format template --template '{{range .}}{{range .Vulnerabilities}}{{if .PkgPath}}npm-tooling{{else}}alpine-os{{end}}|{{.PkgName}} {{.InstalledVersion}}|{{.Severity}}|{{.VulnerabilityID}}{{"\n"}}{{end}}{{end}}' \
  | sort -u \
  | awk -F'|' '
      { key = $1 "|" $2; crit[key] += ($3 == "CRITICAL"); high[key] += ($3 == "HIGH"); seen[key] = 1 }
      END { for (k in seen) { split(k, p, "|"); printf "  %-12s %-26s %5d %5d\n", p[1], p[2], crit[k], high[k] } }' \
  | sort -k1,1 -k4,4nr -k5,5nr \
  | sed "1i\\  $(printf '%-12s %-26s %5s %5s' origin package CRIT HIGH)"

echo
echo "== F. the ignore file =="
cp "$HERE/.trivyignore.yaml" "$SCAN/.trivyignore.yaml"
echo "  week06-node:before, no ignore file:   $(counts)"
echo "  week06-node:before, ignore file:      $(counts --ignorefile /scan/.trivyignore.yaml)"
echo -n "  --exit-code 1 with the ignore file:   "
trivy image --quiet --skip-db-update --input /scan/img.tar --scanners vuln --severity HIGH,CRITICAL \
  --ignorefile /scan/.trivyignore.yaml --exit-code 1 --format template --template '' >/dev/null 2>&1 \
  && echo "exit 0" || echo "exit 1 - the gate still fails"
echo "  which of the ignore file's entries actually applied:"
trivy image --quiet --skip-db-update --input /scan/img.tar --scanners vuln --severity HIGH,CRITICAL \
  --ignorefile /scan/.trivyignore.yaml \
  --format template --template '{{range .}}{{range .Vulnerabilities}}{{.VulnerabilityID}} {{end}}{{end}}' > "$SCAN/left.txt"
for id in $(grep -oE 'CVE-[0-9-]+' "$HERE/.trivyignore.yaml" | sort -u); do
  grep -q "$id" "$SCAN/left.txt" && echo "    $id still reported" || echo "    $id suppressed"
done
echo -n "  the real fix - week07-jobs:1.0, no ignore file at all: "
docker save -o "$SCAN/img.tar" week07-jobs:1.0
trivy image --quiet --skip-db-update --input /scan/img.tar --scanners vuln --severity HIGH,CRITICAL \
  --exit-code 1 --format template --template '' >/dev/null 2>&1 && echo "exit 0" || echo "exit 1"

echo
echo "== G. trivy config: misconfiguration in this week's files =="
docker run --rm -v w6-trivy-cache:/root/.cache -v "$W7:/w7:ro" "$TRIVY" config --quiet \
  --severity HIGH,CRITICAL /w7/exercises 2>&1 | head -40 | sed 's/^/  /'
