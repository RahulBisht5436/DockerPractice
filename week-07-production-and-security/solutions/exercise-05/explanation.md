# Exercise 5 - Explanation

## The full run

```
== A. HIGH and CRITICAL per image ==
  image                       size  all                      fixable
  week07-jobs:1.0           63.9MB  none                     none
  week06-node:before        48.6MB  CRITICAL=4 HIGH=60       CRITICAL=4 HIGH=60
  week06-node:alpine        63.8MB  HIGH=22                  HIGH=22
  week06-hello:scratch       3.4MB  none                     none

== B. a CycloneDX SBOM for week07-jobs:1.0 ==
  components: 56
  by type:    {"library":55,"operating-system":1}
  pg         8.23.1  pkg:npm/pg@8.23.1
  pino       9.14.0  pkg:npm/pino@9.14.0
  redis      5.12.5  pkg:npm/redis@5.12.5
  the Node.js runtime itself: NOT LISTED
  alpine OS packages: 19

== C. scanning the SBOM instead of the image ==
  image: CRITICAL=4 HIGH=60
  sbom:  CRITICAL=4 HIGH=60
  sbom size: 362595 bytes, image tarball: 48642560 bytes

== D. BuildKit's own SBOM and provenance attestations ==
  what the registry now holds under one tag:
    linux/amd64      the image itself
    unknown/unknown  attestation-manifest
  SBOM attestation
    format:     SPDX-2.3 (SPDX, not CycloneDX - BuildKit does not ask)
    generated:  Organization: Anchore, Inc, Tool: syft-v1.57.2, Tool: buildkit-v0.35.2
    packages:   57 vs 56 components in the Trivy SBOM above
  provenance attestation
    predicate:  none
    buildType:  https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md
    builder:    (empty - no CI identity to claim)
    input:      pkg:docker/docker/buildkit-syft-scanner@stable-1?platform=linux%2Famd64 a190379321cf51fba8c284a1834555b55e7bf58d577d574db23370461defc430
    input:      pkg:docker/docker/dockerfile@1 572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
    input:      pkg:docker/node@24-alpine?digest=sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f&platform=linux%2Famd64 deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f

== E. the findings to triage: week06-node:before ==
  origin       package                     CRIT  HIGH
  alpine-os    libcrypto3 3.3.3-r0            1     8
  alpine-os    libssl3 3.3.3-r0               1     8
  alpine-os    musl 1.2.5-r9                  0     2
  alpine-os    musl-utils 1.2.5-r9            0     2
  alpine-os    zlib 1.3.1-r2                  0     2
  alpine-os    busybox 1.37.0-r12             0     1
  alpine-os    busybox-binsh 1.37.0-r12       0     1
  alpine-os    ssl_client 1.37.0-r12          0     1
  npm-tooling  tar 6.2.1                      1    21
  npm-tooling  cross-spawn 7.0.3              1     2
  npm-tooling  brace-expansion 2.0.1          0     5
  npm-tooling  minimatch 9.0.5                0     3
  npm-tooling  glob 10.4.2                    0     1
  npm-tooling  ip-address 9.0.5               0     1
  npm-tooling  pacote 18.0.6                  0     1
  npm-tooling  sigstore 2.3.1                 0     1

== F. the ignore file ==
  week06-node:before, no ignore file:   CRITICAL=4 HIGH=60
  week06-node:before, ignore file:      CRITICAL=2 HIGH=58
  --exit-code 1 with the ignore file:   exit 1 - the gate still fails
  which of the ignore file's entries actually applied:
    CVE-2024-21538 suppressed
    CVE-2026-137197 suppressed
    CVE-2026-137199 suppressed
    CVE-2026-59873 suppressed
    CVE-2026-9496 still reported
  the real fix - week07-jobs:1.0, no ignore file at all: exit 0

== G. trivy config: misconfiguration in this week's files ==

  Report Summary

  ┌────────────────────────────────┬────────────┬───────────────────┐
  │             Target             │    Type    │ Misconfigurations │
  ├────────────────────────────────┼────────────┼───────────────────┤
  │ 01-harden/sudo-demo/Dockerfile │ dockerfile │         0         │
  ├────────────────────────────────┼────────────┼───────────────────┤
  │ app/Dockerfile                 │ dockerfile │         0         │
  └────────────────────────────────┴────────────┴───────────────────┘
```

Scanned on 2026-12-17 with Trivy 0.77.0. Vulnerability counts move as the database moves, so your
numbers will differ; the shape of the result is what this exercise is about.

## Part A - four images, and what the differences are made of

Read the table as three separate changes to one application, each worth a measured amount.

| Image | Base | npm in the runtime layer? | HIGH + CRITICAL |
| --- | --- | --- | --- |
| `week06-node:before` | `node:20.18-alpine` | yes, 10.8.2 | 64 |
| `week06-node:alpine` | `node:24-alpine@sha256:c20202e3…` (pinned 2026-12-08) | yes, 11.21.3 | 22 |
| `week07-jobs:1.0` | `node:24-alpine@sha256:deb5d667…` | no, deleted | 0 |

**Bumping the base removed 42 findings.** All 27 Alpine OS findings in `week06-node:before` -
OpenSSL, musl, zlib, busybox - are gone in `week06-node:alpine`, which runs the same application
code. Nobody wrote vulnerable code; the image simply stopped being rebuilt.

**Deleting npm removed the other 22.** This is the part people get wrong. `week06-node:alpine` is
already a multi-stage build, and it *still* has npm, because `node:*-alpine` installs it in the base
layer. Its remaining 22 findings are all in one package - `tar 7.5.22`, bundled inside npm 11.21.3 -
and upgrading npm would not have helped, because 11.21.3 *is* current. `week07-jobs:1.0` removes the
package manager outright and reports nothing:

```dockerfile
RUN rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx \
           /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg /opt/yarn-*
```

Two things in this table are worth stopping on.

**Size is not a security metric.** `week06-node:before` is the *smallest* of the three Node images,
at 48.6 MB, and has the most findings by a factor of three. `week07-jobs:1.0` is 31% larger and has
none. Smaller images are easier to reason about, which helps indirectly - but "we got it down to
48 MB" is not a security result, and the table says so in one line.

**`--ignore-unfixed` changed nothing.** Not one of the 86 findings across the two Week 06 images is
unfixable. The usual defence - "most of these have no patch, there's nothing we can do" - is an
empirical claim, and here it is simply false. Measure it before you make it.

`week06-hello:scratch` reports zero, which deserves a caveat rather than applause. A `FROM scratch`
image containing one static Go binary has no package database at all, so there is less for a scanner
to be right *or* wrong about. Trivy does read the module list that the Go toolchain embeds in the
binary, and this program imports only the standard library, so the honest reading of that zero is
"nothing known is present", not "nothing is wrong". A scanner can only report what it can identify.

## Part B - what the SBOM contains, and the hole in it

56 components: 55 libraries and 1 operating-system entry, of which 19 are Alpine `apk` packages. The
application's own dependencies are all there with resolvable identifiers:

```
pg    8.23.1  pkg:npm/pg@8.23.1
pino  9.14.0  pkg:npm/pino@9.14.0
redis 5.12.5  pkg:npm/redis@5.12.5
```

**The Node.js runtime is not in the list.** Grep the file for `node` and you get Alpine package
maintainers' email addresses, nothing more. That is not a Trivy bug; it is how package-based
inventory works. Trivy finds things by asking package managers what they installed - the `apk`
database for the OS layer, `package-lock.json` and `node_modules` for the application layer. The
official `node:alpine` images do not install Node through `apk`; they unpack a release tarball into
`/usr/local`. No package manager knows it is there, so no analyser lists it.

Think about what that means. The component with the longest CVE history in the image - the runtime
that parses every HTTP request - is the one component the SBOM does not name. If your supply-chain
process is "generate an SBOM, feed it to a vulnerability service, act on what comes back", you have
built a process that structurally cannot see Node.js. The image scan in part A catches OS and
language packages, and it has the same blind spot.

What to do about it: scan the image *and* track base-image versions separately, as a first-class
input. The provenance attestation in part D records the base image digest, which is exactly the
missing piece - it tells you which `node:24-alpine` went in, so a Node advisory can be matched
against it by hand or by a bot watching the base tag.

## Part C - scanning the SBOM instead of the image

Identical results: `CRITICAL=4 HIGH=60` from the image, `CRITICAL=4 HIGH=60` from its SBOM. The two
inputs are 362 KB and 48.6 MB - the SBOM is **134 times smaller** and carries the same answer.

That ratio is the reason to keep SBOMs. A year from now, when a new advisory lands against `tar`,
answering "which of our releases shipped it?" by pulling 300 images and scanning them is a day's
work and a lot of registry traffic. Answering it by scanning 300 SBOMs sitting in object storage is
a loop that finishes in a minute, and it still works for images that have been deleted from the
registry. The vulnerability database moves; the SBOM does not need to.

The catch is in part B. An SBOM scan can only find vulnerabilities in components the SBOM lists, so
every blind spot in the generator is frozen into the artifact permanently. These two scans agree
*because* neither can see Node.js. Re-scanning an old SBOM answers "what did we ship?" precisely,
and "are we safe?" only as well as the tool that wrote it.

## Part D - BuildKit's own attestations

The results are the point, but getting there required two things worth knowing.

**Only a `docker-container` builder can write attestations.** The default `docker` driver silently
cannot, so the exercise creates one:

```bash
docker buildx create --name w7builder --driver docker-container
```

**The credential helper will ruin your afternoon.** Both the builder boot and the build itself failed
with:

```
ERROR: failed to build: error getting credentials - err: exit status 1, out: ``
```

This is the same failure that made every `docker compose up` fail earlier this week, when
`pull_policy: build` forced a registry round trip on each start. BuildKit reads `~/.docker/config.json`
to resolve the digest-pinned base image; on Docker Desktop that file names a credential helper, and
when the helper misbehaves, builds die - including builds that only touch a local registry needing no
authentication at all. The fix is to give it nothing to ask:

```bash
mkdir -p "$SCAN/dockercfg" && printf '{}' > "$SCAN/dockercfg/config.json"
bx() { DOCKER_CONFIG="$SCAN/dockercfg" docker buildx "$@"; }
```

`127.0.0.1` is insecure-by-default to the Docker CLI, so nothing in this exercise needs credentials.
Worth remembering the shape of the error: *"error getting credentials"* during a build almost never
means a permissions problem with your registry.

### What an attestation actually is

```
linux/amd64      the image itself
unknown/unknown  attestation-manifest
```

One tag, two manifests under an OCI image index. The second has platform `unknown/unknown` and an
annotation `vnd.docker.reference.type: attestation-manifest` pointing at the first by digest. Older
tooling that walks an index looking for a matching platform skips it, which is how attestations ship
without breaking anything - and also why `docker pull` gives you no hint they exist.

### The SBOM attestation

SPDX 2.3, generated by `syft-v1.57.2` inside `buildkit-v0.35.2`, listing **57 packages against
Trivy's 56 components**. Close, not equal. Two tools with different analysers and different ideas
about what counts as one package will never agree exactly, and a CI gate that compares counts between
them will fail for no reason. Note also that BuildKit emits SPDX and Trivy emitted CycloneDX: both
formats are "the standard", and a pipeline consuming SBOMs must handle both or convert.

The real distinction is *when* and *by whom*. Trivy's SBOM is something you ran afterwards against a
finished image; anyone can produce one, including an attacker describing a tampered image. BuildKit's
is produced by the builder, during the build, from the filesystem it assembled - and it is signed into
the registry alongside the image. Week 08 attaches a signature to it, which is the step that makes the
difference load-bearing.

### The provenance attestation

`--provenance=mode=max` records how the image was built:

```
buildType:  https://github.com/moby/buildkit/.../slsa-definitions.md
builder:    (empty - no CI identity to claim)
input:      pkg:docker/node@24-alpine?digest=sha256:deb5d667…
input:      pkg:docker/docker/dockerfile@1
input:      pkg:docker/docker/buildkit-syft-scanner@stable-1
```

`resolvedDependencies` is the useful part: every external input, pinned by digest. Months later it
answers "was this image built from the base we think it was?" without trusting the Dockerfile in git -
which may have been edited since - or the tag, which may have been re-pointed. It is also the piece of
metadata that fills the part B hole, because it names the Node base image that no SBOM analyser could
see.

`builder.id` is empty because this build ran on a laptop with no identity to assert. In GitHub Actions
it carries the workflow URL, and that is where provenance starts being evidence rather than a record:
"built by this workflow, from this commit, on this runner" is a claim someone else can check.

## Parts E and F - triage, and what an ignore file is for

The findings and the reasoning are in [`triage-note.md`](triage-note.md). The short version: 64
findings, 27 from Alpine OS packages and 37 from npm's bundled dependencies, and the per-package
rollup in part E shows why those are two decisions rather than sixty-four. Every CVE in npm's `tar`
has the same location, the same reachability answer and the same fix.

The ignore file is where the exercise earns its keep, because the measured result is a failure:

```
week06-node:before, no ignore file:   CRITICAL=4 HIGH=60
week06-node:before, ignore file:      CRITICAL=2 HIGH=58
--exit-code 1 with the ignore file:   exit 1 - the gate still fails
```

Five carefully-reasoned suppressions moved the number by four and did not change the outcome. That is
the normal case, and it is the right outcome: the 27 OS findings are genuinely reachable - Node links
OpenSSL for every TLS connection it makes - and no amount of YAML changes that. **An ignore file keeps
a backlog legible. It is not a way to get to green.** The change that gets to green is one line:
`week07-jobs:1.0`, with no ignore file at all, exits 0.

Three details in the file itself:

**One entry per CVE, by design.** Trivy supports no wildcard in the `id` field. Suppressing npm's
`tar` means writing twenty-two entries, and the friction is the feature - you cannot silence a class
of findings without reading them. A script that generates the ignore file from the scan output
defeats the entire mechanism.

**`paths` scopes the suppression.** Without it, an entry excusing npm's bundled `tar` would also
silence an application dependency on `tar` added next year:

```yaml
- id: CVE-2026-59873
  paths:
    - usr/local/lib/node_modules/npm/node_modules/tar/package.json
```

**`expired_at` is what makes a suppression safe.** `CVE-2026-9496` carries a date in the past and is
still reported, which the run proves line by line - four `suppressed`, one `still reported`. The
reasoning behind a suppression has a shelf life: "npm is never invoked at runtime" is true until
somebody adds a `postinstall` hook or debugs with `docker exec ... npm ls`. An entry without an expiry
outlives the person who wrote it and the assumptions they made, and becomes invisible. One that
expires comes back and asks again.

That also shows what "not reachable" is really worth. The npm findings are unreachable *given* the
current entrypoint, a read-only root filesystem and dropped capabilities. Remove any one of those and
the reasoning collapses. Unreachable-by-configuration is a much weaker guarantee than not-present,
and it is the reason the triage note records every npm package as **fix**, with the suppressions as a
holding action rather than a verdict.

## Part G - what the misconfiguration scanner did not scan

```
01-harden/sudo-demo/Dockerfile   dockerfile   0
app/Dockerfile                   dockerfile   0
```

Zero misconfigurations, which is a good result for `app/Dockerfile` and a misleading one overall:
**`trivy config` found two files in a directory containing a dozen.** It parses Dockerfiles,
Kubernetes manifests, Terraform, CloudFormation and Helm. It has no Docker Compose parser.

So every control exercise 1 added - `read_only`, `cap_drop: [ALL]`, `no-new-privileges`, `user:`,
`tmpfs` with `noexec` - is invisible to it, because all of it lives in Compose files. Had those
controls been deleted, this scan would still print `0`. The lesson is not about Trivy: **a config
scanner reporting "clean" may simply not be reading your files.** Check the target list before you
believe the verdict, which is why the run keeps the Report Summary table rather than just the count.

It also found nothing to say about `app/Dockerfile`, and that one is earned. The checks that usually
fire - `DS002` last user is root, `DS026` no `HEALTHCHECK`, `DS001` `:latest` base - are all satisfied
already: `USER node`, a digest-pinned base, and a `HEALTHCHECK` supplied by Compose. Week 06 and
exercise 1 did the work; the scanner is confirming it, not finding it.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Treating image size as a security metric | The 48 MB image has 64 findings; the 64 MB one has none | Measure findings, not megabytes |
| Assuming most findings are unfixable | "Nothing we can do" | `--ignore-unfixed` changed nothing here; check before claiming it |
| Multi-stage build, therefore no package manager | 22 HIGH findings, all in npm's bundled `tar` | `node:*-alpine` installs npm in the base; `rm -rf` it in the runtime stage |
| Upgrading npm to fix npm's dependencies | Current npm 11.21.3 still bundles `tar 7.5.22` | Remove it; you cannot patch a tool you do not need |
| Trusting an SBOM as a complete inventory | No Node.js entry, so no Node advisory ever matches | Track base image versions separately; keep the provenance attestation |
| Comparing component counts between tools | 56 vs 57 for the same image, and a red CI gate | Different analysers, different conventions; never gate on cross-tool equality |
| Building attestations with the default driver | `--sbom=true` silently produces nothing | `docker buildx create --driver docker-container` |
| Reading "error getting credentials" as a registry problem | Builds fail against a local registry that needs no auth | The credential helper; point `DOCKER_CONFIG` at an empty config |
| Generating `.trivyignore.yaml` from the scan output | Every finding suppressed, nothing read | One entry per CVE, written by hand, with a statement |
| An ignore entry without `paths` | A future application dependency is silently excused | Scope every entry to the package path you triaged |
| An ignore entry without `expired_at` | A suppression outlives its reasoning, invisibly | Always set a date; the finding comes back for review |
| Expecting the ignore file to turn the gate green | Still `exit 1` after five suppressions | It makes a backlog legible; a current base image is what fixes it |
| Believing `trivy config` covers your Compose files | `0 misconfigurations`, hardening deleted, still `0` | It has no Compose parser; read the target list |
