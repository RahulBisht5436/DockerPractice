# Exercise 1 - Explanation

## The measurements

```
variant        size      layers  works  sh   npm  user   findings
before         48.6MB    8       yes    yes  yes  root   all: CRITICAL=4 HIGH=58 LOW=38 MEDIUM=57  | fixable: CRITICAL=4 HIGH=58 LOW=38 MEDIUM=57
bump           64.4MB    8       yes    yes  yes  root   all: HIGH=20 MEDIUM=6  | fixable: HIGH=20 MEDIUM=6
alpine         63.8MB    7       yes    yes  yes  node   all: HIGH=20 MEDIUM=6  | fixable: HIGH=20 MEDIUM=6
alpine-no-npm  63.8MB    8       yes    yes  no   node   all: none | fixable: none
distroless     53.8MB    22      yes    no   no   65532  all: CRITICAL=1 HIGH=6 LOW=36 MEDIUM=55 UNKNOWN=3  | fixable: CRITICAL=1 HIGH=6 LOW=14 MEDIUM=12 UNKNOWN=3
minimal        55.0MB    6       yes    yes  no   node   all: none | fixable: none
where the findings are:
  before:     103 alpine (os package)
  before:      54 node-pkg usr/local/lib/node_modules/npm (npm bundled deps)
  alpine:      26 node-pkg usr/local/lib/node_modules/npm (npm bundled deps)
  distroless:     101 debian (os package)
base images, for reference:
  node:20.18-alpine                             47.5MB
  node:24-alpine                                62.8MB
  gcr.io/distroless/nodejs24-debian12:nonroot   52.7MB
```

Sizes are compressed (what a pull downloads). Scanned with Trivy 0.77.0 on 2026-12-08; your counts will
differ, because vulnerability databases change daily. That is the point of scanning in CI rather than
once.

## What each change did

**The base bump made the image bigger and much safer.** `node:20.18-alpine` was a stale, end-of-life
tag on Alpine 3.21.3: 103 findings in OS packages (including critical OpenSSL issues) and 54 in npm's
bundled dependencies. `node:24-alpine` is 16 MB larger, because Node 24's binary is larger, and has no OS
findings at all. **The single biggest security improvement was not multi-stage. It was no longer running
a base image that had been frozen for almost two years.** That is also why pinning a tag is not enough on its own: Week 01's "floating
`20` tag" and Week 02's pinned `20.18` both end up stale. Pin by digest and let a bot bump it (concepts
section 8).

**Multi-stage alone saved 0.6 MB for this app.** Week 02 already used `npm ci --omit=dev` and cleaned the
npm cache in the same layer, so there was little left for a build stage to leave behind. Multi-stage
gave a non-root user and a cleaner structure, but no meaningful size change. For an interpreted app
with no build step, the runtime stage still needs the runtime: the size is the base image.

Compare exercise 2, where the same technique took a Go service from a 317 MB builder image to 3.35 MB.
**Multi-stage pays off in proportion to how much of the build is not needed at runtime**: compilers,
TypeScript, bundlers, native build tools, test dependencies. For a Node app with a real build step
(TypeScript, a frontend bundle), or with native modules that need `python3`, `make` and `g++` to compile,
the difference is hundreds of megabytes.

**All 26 remaining findings are in npm, which the app never uses.** Every finding in the `bump` and
`alpine` images sits under `/usr/local/lib/node_modules/npm`, mostly npm's bundled copy of `tar`. The
application's own 83 packages had none. In production, the container runs `node server.js`; npm is
build tooling that the base image happens to carry.

**`alpine-no-npm` deletes npm, yarn and corepack in the runtime stage**: zero findings, and the same
63.8 MB, because the deletion happens in a later layer and the bytes remain in the base layer (Week 02).
The value is not size: nothing in the running container can execute npm, and the scan reports what is
actually reachable. This is the most practical result of the exercise.

**Distroless** has no shell, no package manager and a non-root default user (65532), and is 10 MB smaller
than Alpine. It shows **more** findings: 101 in Debian packages. Two reasons:

1. **Different reporting policies.** Debian's security tracker lists vulnerabilities that have no fix
   yet, and many it rates as not worth fixing. Alpine's security database lists only vulnerabilities that
   have a fix. `--ignore-unfixed` removes 65 of distroless's 101 findings and none of Alpine's. **Comparing
   raw counts across distributions compares bookkeeping, not risk.**
2. **Real lag.** The remaining critical (`libssl3`, CVE-2026-31789) and 6 high findings have Debian fixes
   that the distroless image did not include yet on the day of the scan, even though the digest was
   resolved that morning. Distroless images are rebuilt on Google's schedule, not yours.

**`minimal`** (bare `alpine:3.25` plus the `node` binary copied from the official image) scanned clean
and is about 9 MB smaller than the `alpine` variant. It is also the most fragile option: the Alpine release must
match the one the official Node image was built on, because the binary depends on that release's
`libstdc++` and `musl`, and nobody tests or patches the combination for you.

## What the scanner cannot see

```
alpine:     packages named node/nodejs: []  total packages: 250
distroless: packages named node/nodejs: []  total packages: 95
minimal:    packages named node/nodejs: []  total packages: 103
```

Trivy did not identify the **Node.js runtime itself** in any variant. The official images install Node
from a tarball, not through the OS package manager, so there is no package database entry to match
against. A vulnerability in Node 24.23.0 would not appear in any row of the table. Scanners report on
packages they can identify. Anything copied in as a bare binary (as `minimal` does, and as every
`COPY --from=` of a tool does) is invisible to them. Track runtime versions separately: the Node release
schedule and security releases, and a bot that bumps the base image.

## Recommendation

For this app: **Solution A plus the npm removal** (`Dockerfile.alpine-no-npm`), pinned by digest with
automated bumps. It keeps a shell for debugging (Week 07 will reconsider that), runs as non-root, and
ships only what runs. Choose **distroless** when "no shell" is a requirement and you rebuild often enough
to pick up its fixes. Avoid **minimal** unless you own the upgrade process for both halves.

## Common mistakes

| Mistake | Consequence | Fix |
| --- | --- | --- |
| Expecting multi-stage to shrink an interpreted app with no build step | Disappointment, or a misleading benchmark | Measure; the runtime stage still needs the runtime |
| Pinning a tag (`20.18-alpine`) and never bumping it | Accumulates known vulnerabilities silently | Digest pin plus Renovate or Dependabot |
| Comparing raw CVE counts between Alpine and Debian images | Wrong conclusions | Compare `--ignore-unfixed` counts, and look at what is reachable |
| Mounting the Docker socket into a scanner | The scanner gets root on the host | `docker save` and `--input` |
| Building on Alpine, running on distroless | Native modules fail to load (musl versus glibc) | Same libc family in both stages |
| Treating a clean scan as "secure" | Misses runtime binaries and anything copied in | Know what the scanner identifies |
