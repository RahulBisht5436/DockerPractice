# Week 06 Interview Questions - Advanced Builds

---

## Level 1 - Junior and mid-level

### Q1. What is a multi-stage build, and why use one?

**Short answer**: A Dockerfile with several `FROM` instructions. Each starts a new stage, later stages copy
selected files from earlier ones, and only the final stage becomes the image. It keeps build tools out of
the runtime image.

**Deeper explanation**: Compilers, package managers, source code and caches stay in stages that are thrown
away. The saving depends on how much of the build is not needed at runtime: a Go service went from a
317 MB builder to a 3.35 MB image, while a Node API with no build step saved under 1 %, because its runtime
stage still needs Node and `node_modules`.

**Follow-ups**: "Does a secret used in a build stage leak?" (Not into the final image's layers, but it can
leak through copied files, a pushed intermediate target, or an exported cache. Use secret mounts.)

---

### Q2. What does `--target` do?

**Short answer**: Builds a named stage, and only the stages it depends on, instead of the last stage.

**Deeper explanation**: BuildKit turns the Dockerfile into a dependency graph and skips stages the target
does not need, so one Dockerfile can produce `dev`, `test` and `prod` images cheaply. Keep `prod` as the
last stage so that a plain `docker build .` produces it.

---

### Q3. What is `scratch`?

**Short answer**: An empty base image: no files at all. It is used for static binaries.

**Deeper explanation**: Everything the program needs must be copied in. Typical gaps: a dynamic loader and
libc (use a static binary), CA certificates for TLS, time zone data, and `/etc/passwd` (so use a numeric
`USER`). There is no shell, so health checks and debugging need other approaches.

---

### Q4. Why pin a base image by digest instead of by tag?

**Short answer**: A tag can be moved to different content at any time; a digest identifies exactly one
piece of content.

**Deeper explanation**: `node:24-alpine` changes every time it is rebuilt, which brings fixes and also
unreviewed changes. A digest makes builds reproducible. The cost is that a digest never updates itself, so
pair it with Renovate or Dependabot, which open a pull request when the tag moves. Keep the tag next to the
digest (`node:24-alpine@sha256:...`) so humans and bots know what it tracks.

---

### Q5. What is the difference between Alpine and Debian-based images?

**Short answer**: Alpine uses musl libc and BusyBox and is much smaller; Debian uses glibc and GNU tools.

**Deeper explanation**: Most software works on both, but binaries and native modules built for one libc do
not run on the other, and musl differs in DNS resolution behaviour, locale support and some performance
characteristics. Build and runtime stages must use the same libc family. "Slim" Debian variants are a
middle ground: glibc compatibility at a fraction of the full image's size.

---

### Q6. What is a BuildKit cache mount?

**Short answer**: `RUN --mount=type=cache,target=PATH` gives a step a directory that persists on the
builder between builds but is never written into an image layer.

**Deeper explanation**: It is for package manager and compiler caches, so that a dependency change does not
re-download or recompile everything. It is local to one builder, so fresh CI runners start empty, and
`--no-cache` empties it.

---

## Level 2 - Mid to senior

### Q7. A Go binary runs on your laptop and in a Debian image, but in `scratch` it fails with `exec /app: no such file or directory`. The file is definitely there. Explain.

**Short answer**: The binary is dynamically linked. The missing file is the dynamic loader named in the
binary's header (`/lib64/ld-linux-x86-64.so.2`), not the binary.

**Deeper explanation**: With a C compiler available, Go enables cgo by default, and packages such as `net`
then link against libc. `ldd` on the binary shows it. `CGO_ENABLED=0` produces a fully static binary.
The same Dockerfile often "works" with `golang:alpine` because that image has no C compiler, so cgo is
off. Once it runs, expect the next failures: TLS certificate verification and time zone lookups.

---

### Q8. A scanner reports 26 high-severity vulnerabilities in your Node image. How do you triage them?

**Short answer**: Find where each finding lives and whether it is reachable before deciding anything.

**Deeper explanation**: Look at each finding's package path. In this course's measurement, all 26 were in
npm's own bundled dependencies under `/usr/local/lib/node_modules/npm`, which the running application never
executes; the app's packages had none. Options, in order: update the base image; remove tooling the
runtime does not need (deleting npm made the count zero); accept with a written reason if unreachable.
Also check `--ignore-unfixed`: findings with no available fix need a different decision from those that
only need a rebuild.

**Follow-ups**: "Why did the distroless image show more findings than Alpine?" (Debian lists unfixed and
low-priority issues; Alpine lists only fixed ones. Compare fixable counts.)

---

### Q9. Your image scan is clean. Is the image free of known vulnerabilities?

**Short answer**: No. It is free of known vulnerabilities in the packages the scanner could identify.

**Deeper explanation**: Scanners inventory OS package databases and language manifests. A runtime installed
from a tarball, as the official Node images do, did not appear in any scan this week, and nor does any
binary copied in with `COPY --from`. Vendored code, statically linked libraries and the application's own
code are also outside what a dependency scanner checks. Track runtime versions separately, keep base
images current, and generate an SBOM to know what is actually in the image.

---

### Q10. How do you make sure test dependencies never reach the production image?

**Short answer**: Build the production stage from a dependency stage that only installed production
dependencies, and prove it with a check that must fail.

**Deeper explanation**: Two dependency stages (`npm ci` and `npm ci --omit=dev`) sharing a base stage; dev
and test build on the first, prod on the second. Copying everything and then pruning works until someone
gets the prune wrong. Verify in CI: `node -e "require('supertest')"` in the prod image must fail with
`Cannot find module`.

---

### Q11. Your CI pipeline runs `docker build .` and the Dockerfile has a test stage that runs `npm test`. A broken commit shipped. How?

**Short answer**: The default target is the last stage, and if the production stage does not depend on the
test stage, BuildKit never runs it.

**Deeper explanation**: Measured: a context with a failing test built the production image successfully.
Fixes: build `--target test` as a separate required CI step (or `docker buildx bake` with a group that
includes it), or make production depend on the test stage (`COPY --from=test` of a marker file). Also
remember that test steps are cached: an unchanged context does not re-run tests.

---

### Q12. You added cache mounts to speed up builds, and CI is no faster. Why?

**Short answer**: Cache mounts live on the builder that ran the build. Ephemeral CI runners start with an
empty builder every time.

**Deeper explanation**: On a persistent builder they save downloads and compilation; on fresh runners they
save nothing. CI needs the **layer** cache exported and imported (`--cache-to` / `--cache-from` with a
registry or `type=gha` backend), or a persistent remote builder. Also check that nothing passes
`--no-cache`, which empties cache mounts, and measure: on a fast network with a modest dependency tree,
the saving can be a second or nothing at all.

---

### Q13. What is a multi-platform image, and how does a client choose which one to run?

**Short answer**: A tag that points to an image index listing one image manifest per platform. The client
picks the manifest matching its OS and architecture and pulls only that image.

**Deeper explanation**: `docker buildx imagetools inspect` shows the index. BuildKit also adds attestation
manifests (provenance, and SBOMs when requested), listed as `unknown/unknown` and ignored when choosing
what to run. `--platform` overrides the choice; with QEMU registered through `binfmt_misc`, an arm64 image
then runs on amd64, under emulation.

---

## Level 3 - Senior and staff

### Q14. Your arm64 image build takes 20 minutes and the amd64 one takes 90 seconds on the same runner. What is going on, and what are the options?

**Short answer**: The arm64 build is running its compiler under QEMU emulation. Cross-compile, or use a
native arm64 builder.

**Deeper explanation**: Without `FROM --platform=$BUILDPLATFORM`, the build stage uses the arm64 base image,
so every instruction in it executes as emulated arm64 code. Measured this week: 103 seconds emulated
versus 7.4 seconds cross-compiled for a small Go service. For Go, Rust, .NET and Java, run the build stage
natively and pass `TARGETOS` / `TARGETARCH` to the toolchain. For ecosystems that compile native code at
install time (npm `node-gyp` addons, Python wheels from source), emulate only that step, use prebuilt
binaries, or build each platform on native runners and merge the manifests. The last option is what
large organisations converge on: native is fastest and avoids emulation-only bugs.

---

### Q15. Define a base image policy for an organisation with 200 services.

**Short answer**: A small set of approved, owned base images, pinned by digest, updated automatically, and
scanned continuously, with the build and runtime stages separated.

**Deeper explanation**:

- **Approved bases**: a handful per language (for example a glibc runtime, a distroless or hardened
  variant, a static base for compiled languages), maintained by a platform team or bought with a patch SLA
  (Docker Hardened Images, Chainguard). Fewer bases means fewer things to patch and shared layer caching.
- **Pinning**: digests in Dockerfiles; Renovate or Dependabot opening pull requests on every upstream
  rebuild, with automerge when tests pass for patch-level changes.
- **Structure**: multi-stage everywhere; no package managers or shells in runtime images by default, with
  a documented debugging path (`docker debug`, ephemeral debug containers in Kubernetes).
- **Scanning**: in CI as a gate on fixable critical and high findings, plus scheduled rescans of deployed
  images, because databases change daily. Exceptions are recorded with a reason and an expiry date.
- **Visibility**: SBOMs attached to every image, so "which services run this vulnerable library" is a
  query, not an investigation.
- **Measure** size, findings and rebuild lag per base, because "we patch quickly" needs evidence.

---

### Q16. Distroless, Alpine, or a hardened commercial image: how do you decide?

**Short answer**: By libc compatibility, operational needs (a shell for debugging), and above all who
patches it and how fast, not by size alone.

**Deeper explanation**: Alpine is small, familiar and patched quickly, but musl causes occasional
compatibility and DNS surprises, and it ships a shell and package manager. Distroless removes the shell
and package manager and uses glibc, but you cannot `exec` into it, and it is rebuilt on its maintainer's
schedule (the image measured this week lacked a Debian OpenSSL fix that was already available). Hardened
commercial images add minimal contents, frequent rebuilds and a contractual SLA, at a cost and with vendor
dependence. For most teams: distroless or hardened for production runtime, a matching `-slim` image for
build stages, and Alpine where size matters and musl has been tested.

---

### Q17. A developer argues that deleting npm from the runtime image is pointless because the image stays the same size. Respond.

**Short answer**: They are right about size and wrong about the point. The deletion removes 26 reachable
findings and a tool an attacker could use.

**Deeper explanation**: Deleting files in a later layer leaves the bytes in the base layer, so the image is
the same size (Week 02). But the running container's filesystem no longer contains npm, so nothing can
execute it, scanners stop reporting it, and incident responders have less to triage. Size and attack
surface are different properties: the measurement this week went from 26 findings to 0 at an identical
63.8 MB. If size also matters, the fix is a runtime base without npm (distroless, or a minimal image),
not a deletion.
