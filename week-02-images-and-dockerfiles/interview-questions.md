# Week 02 Interview Questions - Images and Dockerfile Authoring

---

## Level 1 - Junior and mid-level

### Q1. What is a Docker layer?

**Short answer**: A layer is the set of filesystem changes produced by one image-building instruction
(`FROM`, `RUN`, `COPY`, `ADD`). An image is an ordered stack of read-only layers, unioned together by a
storage driver into a single filesystem view.

**Deeper explanation**: Layers are content-addressed, meaning a layer's identity is the digest of its
contents. That gives you three properties for free: deduplication (ten images on the same base share
one copy on disk), efficient transfer (`docker pull` fetches only layers you lack), and cacheability.
Metadata instructions such as `ENV` and `WORKDIR` do not create filesystem layers; they modify the image
config and appear as `0B` entries in `docker history`.

**Follow-ups**: "Which instructions create layers?" "Why does the same base image not cost disk space
twice?"

---

### Q2. Why do we put `COPY package.json` and `RUN npm ci` before `COPY . .`?

**Short answer**: To isolate the expensive, rarely-changing dependency installation from the cheap,
constantly-changing source copy, so that editing source code does not invalidate the cached dependency
layer.

**Deeper explanation**: The cache key for a `COPY` includes a checksum of the copied files' contents. If
`COPY . .` is above `RUN npm ci`, then changing one character in one source file changes that layer's
key, which cascades: every instruction after it must re-execute, including the dependency install. By
copying only the manifest and lockfile first, the install layer's key depends solely on those two files,
so it is reused until a dependency actually changes. On a real project this is routinely the difference
between a 90-second and a 3-second rebuild.

**Follow-ups**: "What is the equivalent for Python/Java/Go?" (`requirements.txt`, `pom.xml` with
`dependency:go-offline`, `go.mod` + `go.sum`.) "What if a developer adds a dependency?" (That layer
rebuilds, which is correct and expected.)

---

### Q3. What is the difference between `COPY` and `ADD`?

**Short answer**: `COPY` copies files and directories from the build context, and does nothing else.
`ADD` does that plus auto-extracts local tar archives and can download remote URLs.

**Deeper explanation**: `ADD`'s extra behaviour is a liability. Auto-extraction is implicit and can
surprise you; URL downloads bypass proper cache semantics, cannot verify checksums by default, and make
the build depend on an external host's availability. For a remote file, prefer
`RUN curl -fsSL URL -o file && echo "<sha256>  file" | sha256sum -c` so that the download is verified
and you control the cache boundary. The rule every linter enforces: use `COPY` unless you are
deliberately extracting a local tarball.

---

### Q4. What does `.dockerignore` do and why does it matter?

**Short answer**: It excludes paths from the build context before the context is sent to the builder, so
those files are never transferred and can never be copied into an image.

**Deeper explanation**: Four benefits. Speed (a context with `node_modules` and `.git` can be hundreds of
megabytes). Correctness (if `node_modules` is copied from the host via `COPY . .`, host-compiled native
modules overwrite the correctly-built ones in the image and fail at runtime). Security (`.env`, cloud
credentials, private keys, and `.git`, which contains every secret ever committed, must never enter a
layer). Cache stability (churning files such as logs and coverage output stop invalidating `COPY`
layers).

**Follow-ups**: "What should always be in it?" "If a file is in `.dockerignore` but you `COPY` it
explicitly, what happens?" (It is still excluded; the filter applies to the context itself.)

---

### Q5. What is the difference between `CMD` and `ENTRYPOINT`?

**Short answer**: `ENTRYPOINT` declares what the container *is* (the executable). `CMD` provides default
*arguments* that the user can override by appending arguments to `docker run`. With both set, the run
arguments replace `CMD` and are appended to `ENTRYPOINT`.

**Deeper explanation**: Walk through the four combinations (see the table in `01-concepts.md` section 7).
The practical guidance: for an application image, `CMD` alone is fine and conveniently keeps
`docker run myapp sh` working for debugging. For a CLI tool image, `ENTRYPOINT` with the binary and
`CMD` with `--help` makes the image behave exactly like the native tool. `--entrypoint` overrides the
entrypoint at run time, which is the standard way to debug an image whose entrypoint is broken.

**Follow-ups**: "`ENTRYPOINT ["echo"]`, `CMD ["hello"]`. What does `docker run img world` print?"
(`world`.)

---

### Q6. What is the difference between shell form and exec form?

**Short answer**: Shell form (`CMD node server.js`) wraps the command in `/bin/sh -c`, so PID 1 is the
shell. Exec form (`CMD ["node", "server.js"]`) runs the binary directly, so PID 1 is your application.

**Deeper explanation**: This is not style; it is a correctness bug. `docker stop` sends `SIGTERM` to
PID 1. `sh` does not forward signals to its children, so with shell form your application never receives
the signal, the 10-second grace period elapses, and both are `SIGKILL`ed. The visible symptoms are slow
deploys and dropped in-flight requests that look like random flakiness. Shell form also means an extra
process and no zombie reaping. If you genuinely need shell features, use
`ENTRYPOINT ["sh", "-c", "exec node server.js"]`, where the `exec` builtin replaces the shell so your
process still becomes PID 1.

**Red flags**: Describing it purely as a formatting preference.

---

### Q7. What is the difference between `ARG` and `ENV`?

**Short answer**: `ARG` is build-time only and is not present in the running container. `ENV` is set at
build time and persists into the container's environment. `ARG` is supplied with `--build-arg`, `ENV`
can be overridden with `-e` at run time.

**Deeper explanation**: Scope rules catch people out: an `ARG` declared before `FROM` can be used in
`FROM` but must be re-declared inside the stage to be used there. Neither is safe for secrets: build
arguments are recorded in `docker history`, and `ENV` values appear in `docker inspect` and in every
process environment inside the container. The correct mechanism for a build-time credential is a
BuildKit secret mount, which is never committed to a layer.

---

### Q8. Why doesn't deleting files in a later `RUN` make the image smaller?

**Short answer**: Because layers are additive. A deletion in a later layer records a whiteout marker;
the data remains in the earlier layer and is still shipped with the image.

**Deeper explanation**: This is why cleanup must happen in the *same* `RUN` that created the files:
`apt-get update && apt-get install ... && rm -rf /var/lib/apt/lists/*` works because the lists are
created and removed before the layer is committed. It is also why `docker history` can report a larger
total than `du -sh /` inside a running container: the history reports what is shipped, `du` reports
what is visible. The general solution for build artifacts is a multi-stage build (Week 06).

---

### Q9. How would you find out why an image is 1.5 GB?

**Short answer**: `docker history --no-trunc IMAGE` to see per-layer sizes and the instruction that
created each, then `dive` for a file-level breakdown.

**Deeper explanation**: The usual culprits, in rough order of frequency: a `COPY . .` that swept in
`node_modules`, `.git` or test fixtures because `.dockerignore` was missing; an `apt-get install`
without `--no-install-recommends`; a package manager cache left in a layer; build tooling (compilers,
JDK, `build-essential`) shipped in the runtime image; and a large base image (`node:20` instead of
`node:20-alpine` or `-slim`).

---

### Q10. What does `EXPOSE` do?

**Short answer**: Nothing at runtime. It is metadata documenting which port the image expects to serve
on, and it is used by `docker run -P` to pick ports to publish automatically. Actual publishing is done
by `-p` or by Compose's `ports:`.

---

## Level 2 - Senior engineer

### Q11. Walk me through how the Docker build cache decides whether to reuse a layer.

**What a strong answer covers**:

- The cache is evaluated instruction by instruction against a **cache key** derived from the parent
  layer's digest plus instruction-specific data.
- For `RUN`, the key is the parent plus the literal command string. Docker has no idea what the command
  does. Consequence: `RUN apt-get upgrade -y` is a cache hit forever, so you cannot patch by running
  upgrade; you patch by rebuilding on a newer base.
- For `COPY`/`ADD`, the key includes a checksum of the copied files' **contents** and metadata. Touching
  a file without changing its bytes does not invalidate.
- A miss **cascades**: everything after the first miss re-executes, because each instruction's input is
  the previous filesystem state.
- `ARG` values participate from their first use onwards, which is why `ARG BUILD_DATE` near the top of a
  Dockerfile destroys the cache on every build.
- BuildKit changes the model meaningfully: it builds a DAG rather than a linear list, so independent
  stages can be computed in parallel and unused stages skipped entirely. It also supports cache mounts
  (`RUN --mount=type=cache`) for package manager caches that persist across builds without entering a
  layer, and external cache backends (registry, GitHub Actions cache) so CI is not cold.

**Follow-up**: "How do you get cache reuse in CI, where every runner starts empty?"
(`--cache-from`/`--cache-to` with a registry or `type=gha` backend; Week 08.)

---

### Q12. A teammate's Dockerfile builds in 4 minutes every time, even for a one-line code change. How do you fix it, and how do you prove the fix?

**Structured answer**:

1. **Reproduce and measure first.** `time docker build .` twice in a row with no changes. If the second
   build is also 4 minutes, the cache is not being used at all. If the second is fast but a code change
   makes it slow again, it is an ordering problem.
2. **Read the build output for the first `CACHED` miss.** `--progress=plain` shows exactly which step
   breaks. That step is the problem, not the slow step after it.
3. **Likely causes**, in order of frequency: `COPY . .` above the dependency install; a missing
   `.dockerignore` so that the context hash changes whenever any local file changes; an `ARG` or `LABEL`
   containing a timestamp or git SHA placed early; `--no-cache` left in a script; a CI runner with no
   cache backend.
4. **Fix**, then **prove it with numbers**: record build time and transferred context size before and
   after. "It feels faster" is not a result; "94 s to 3.2 s, context 142 MB to 180 kB" is.
5. **Prevent regression**: add hadolint to CI, and consider a build-time budget check.

**What the interviewer is testing**: Whether you measure, whether you read build output, and whether you
report outcomes quantitatively.

---

### Q13. What is wrong with this Dockerfile?

```dockerfile
FROM node:latest
ADD . /app
WORKDIR /app
RUN npm install
RUN apt-get update
RUN apt-get install -y curl
ENV API_KEY=sk-live-abc123
EXPOSE 3000
CMD npm start
```

**Expected findings, roughly in order of severity**:

1. **`ENV API_KEY=sk-live-abc123`** - a live secret baked into the image. It is readable by anyone with
   the image via `docker history` or `docker inspect`, and it is in the registry forever. This is an
   incident, not a style issue, and the key must be rotated. Supply secrets at run time.
2. **`CMD npm start` in shell form** - PID 1 becomes `sh`, and additionally `npm` does not forward
   signals well, so `SIGTERM` never reaches Node. Use `CMD ["node", "server.js"]`.
3. **`ADD . /app` before `npm install`** - destroys dependency caching, and `ADD` should be `COPY`.
   Also, with no `.dockerignore`, this copies `node_modules`, `.git` and any `.env` into the image.
4. **`FROM node:latest`** - unpinned and non-reproducible; `latest` for the Node image is also
   the large Debian variant, roughly 1.1 GB.
5. **`npm install` rather than `npm ci`** - non-deterministic dependency resolution.
6. **Split `apt-get update` / `apt-get install`** - the stale-index cache trap, plus no
   `--no-install-recommends` and no `rm -rf /var/lib/apt/lists/*`.
7. **Runs as root** - no `USER` instruction (Week 07).
8. **No `HEALTHCHECK`**, no OCI labels, single stage shipping build tooling.

**What the interviewer is testing**: Prioritisation. A candidate who lists the secret first and labels it
as requiring key rotation is operating at a different level from one who starts with "you should pin the
base image."

---

### Q14. How do you handle a build that needs a private registry token or SSH key?

**Answer**: Never with `ARG` or `ENV`, because both are recoverable from the published image. Three
correct options:

1. **BuildKit secret mounts** - the default answer:
   ```dockerfile
   # syntax=docker/dockerfile:1
   RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci
   ```
   ```bash
   docker build --secret id=npmrc,src=$HOME/.npmrc .
   ```
   The file is mounted into the `RUN` only, and is never part of any layer.
2. **SSH agent forwarding** for private git dependencies:
   `RUN --mount=type=ssh git clone git@github.com:org/private.git` with `docker build --ssh default`.
3. **Avoid the need entirely** by resolving private dependencies in a separate build stage or
   pre-vendoring them, so the credential is used outside the image build.

**Follow-up**: "How would you check whether a secret already leaked into an existing image?"
(`docker history --no-trunc`, `docker inspect` for env, and extracting layers with `docker save` and
scanning the tar; tools like trufflehog can scan image filesystems. And then rotate the credential,
because an image in a registry cannot be un-published reliably.)

---

### Q15. When would you deliberately use more layers rather than fewer?

**Answer**: Almost always, in modern Docker. The "fewer layers is better" guidance is a holdover from
AUFS-era limits and per-layer overhead. Today the cache is the dominant concern, and more granular
layers mean better reuse.

Deliberately split when:
- The steps have **different change frequencies** (dependencies versus source). This is the main reason.
- One step is expensive and another is cheap; combining them means paying for the expensive one on every
  cheap change.
- Separate layers aid debugging: you can `docker run` an intermediate layer to see what the filesystem
  looked like at that point.

Deliberately combine when:
- A step creates files that a later step in the same logical operation deletes (apt lists, build caches,
  downloaded tarballs). Combining is the *only* way to keep them out of the image.
- Steps are inseparable in meaning, such as `update` and `install`, where splitting introduces the
  stale-index bug.

The framing that signals seniority: **optimise for cache behaviour and image contents, not for layer
count.**

---

### Q16. How do you make a build reproducible?

**Answer**: In increasing order of strictness.

- **Pin the base image by digest**, not just by tag. A tag is a mutable pointer.
- **Lock dependencies** and install from the lockfile (`npm ci`, `pip install -r` with hashes,
  `cargo build --locked`, `go mod download` with a committed `go.sum`).
- **Pin OS packages** to versions where the distribution supports it, and be aware that distro mirrors
  remove old versions, so full apt-level reproducibility usually requires a snapshot mirror.
- **Avoid non-deterministic inputs**: timestamps, random IDs, `curl` from a mutable URL, anything that
  reads the network without a checksum.
- **Control timestamps** with `SOURCE_DATE_EPOCH` and BuildKit's `rewrite-timestamp` support if you need
  bit-for-bit reproducibility.
- **Record provenance**: build attestations and SBOMs so you can prove what went in (Week 07 and 08).

The honest senior answer also names the tension: full bit-for-bit reproducibility is expensive and rarely
necessary. What most teams actually need is *deterministic dependency resolution* plus *provenance*, so
that the same source produces functionally identical images and you can always say what is inside one.

---

### Q17. `docker history` shows a 300 MB layer created by `COPY . .`, but the application source is only 2 MB. What happened?

**Answer**: The build context contained far more than the source. The checks, in order:

1. Is there a `.dockerignore`? Usually the answer is no.
2. `docker run --rm IMAGE du -sh /app/* | sort -h` to find the bulk.
3. Typical finds: `node_modules` (also a correctness bug, since host-built native modules now shadow the
   container-built ones), `.git` (which carries full history and any secret ever committed), test
   fixtures, build output from a previous local build, log files, or a `venv`/`target` directory.

The fix is a `.dockerignore`, and the verification is to rebuild and compare both the transferred context
size in the build output and the resulting layer size.

---

### Q18. Your team has 30 microservices with 30 nearly identical Dockerfiles. How do you manage that?

**Answer**: Treat Dockerfiles as code that needs its own abstraction strategy, and be explicit about the
trade-off between duplication and coupling.

Options, with trade-offs:
- **Golden base images per language**, built and patched centrally, with services using
  `FROM registry/base/node:20`. Benefit: one place to patch a CVE. Cost: a release process and ownership
  for those bases, plus the risk of becoming a bottleneck.
- **Templates/scaffolding** (cookiecutter, Backstage software templates, a `create-service` CLI).
  Benefit: teams keep autonomy and a readable local Dockerfile. Cost: template drift, since generated
  files diverge the moment they are generated.
- **Shared build definitions** (`docker buildx bake` HCL files, or shared CI workflow templates) so that
  caching, multi-arch, scanning and SBOM generation are centralised even if Dockerfiles are local.
- **Linting and policy as the floor**: hadolint plus a conftest/OPA policy in CI, so standards are
  enforced rather than documented.

What a strong answer adds: **do not try to eliminate all duplication.** A Dockerfile is a readable,
local, debuggable artifact, and over-abstracting it (templating engines, inheritance chains) makes
incident response much harder. The high-value centralisation is the *base image* and the *pipeline*, not
the Dockerfile text.

---

## Level 3 - Architect and staff

### Q19. Design a base image strategy for an organisation with 300 services across Node, Python, Java and Go.

**Framing**: This is a supply-chain problem, and the question is really "how fast can you patch 300
services when a critical CVE drops."

A strong answer covers:

1. **A layered hierarchy, with explicit ownership.**
   - Upstream vendor images (Debian/Alpine/UBI) as the only external dependency.
   - An organisation-wide hardened base: CA certificates, timezone data, standard non-root user, no
     shell in runtime variants where practical.
   - Per-language bases built on that: `base/node:20`, `base/python:3.12`, `base/jre:21`, and a
     distroless or scratch runtime for Go.
   - Service images built on the per-language base. Services never reference an external registry
     directly.
2. **Automated rebuild cadence.** Nightly or weekly rebuilds of every base, plus event-driven rebuilds
   when upstream publishes. The important metric is **mean time to patch across the fleet**, and the
   only way to make it small is to make rebuild-and-redeploy boring and automatic.
3. **Pinning with automated bumping.** Services pin base digests for reproducibility; a bot raises PRs
   when the base moves. Pinning without automation is how you get a fleet of 2-year-old bases.
4. **Registry topology.** A pull-through cache for upstream (rate limits and availability), an internal
   registry of record for all first-party images, immutable tags, and retention policy. Egress cost and
   Docker Hub rate limiting are both real operational issues at this scale.
5. **Provenance and attestation.** Signed images (cosign/Sigstore), SBOM per image, build provenance.
   This is what lets you answer "are we affected by this CVE and where" in minutes rather than days.
6. **Enforcement.** Admission policy that rejects unsigned images, images from unapproved registries, or
   images running as root. Policy enforced at admission rather than in a wiki.
7. **Golden-path developer experience.** A scaffolding template, a shared `bake` definition, and a local
   Compose stack, so the compliant path is also the easiest path. If the secure path is slower, teams
   route around it.
8. **Explicit exceptions process.** There will be a service that needs an unusual base. Have a documented
   way to say yes with an owner and an expiry date, rather than pretending it will not happen.

**The architect-level signal**: naming *mean time to patch* as the metric the whole design serves, and
acknowledging the organisational costs (base image team, exception handling, migration effort) rather
than presenting a purely technical diagram.

---

### Q20. Build time is 18 minutes and developers complain. How do you approach it as an architect rather than as an engineer?

**Answer**: An engineer optimises the Dockerfile. An architect first asks what is actually being paid for
and by whom.

1. **Quantify the cost.** 18 minutes times builds per day times developers, converted into engineer-hours
   and into CI spend. This decides how much investment is justified, and it is usually a much larger
   number than people expect, which is how you get funding for the work.
2. **Measure where the time goes** before changing anything: context transfer, base image pull,
   dependency resolution, compilation, tests, image push. Teams routinely optimise the wrong stage.
3. **Address the structural causes, not just the Dockerfile.**
   - No cache backend in CI (every build cold) is usually the single biggest win.
   - Monolithic builds that rebuild everything for a one-line change: introduce per-component builds or
     a build system with proper dependency tracking (Bazel, Nx, Turborepo) if the monorepo warrants it.
   - Tests inside the image build, which cannot be parallelised and cannot be retried independently.
     Move them to separate CI jobs that run against a built image.
   - Under-provisioned runners, or emulated multi-arch builds (QEMU `arm64` builds can be 10x slower
     than native; use native runners per architecture and merge manifests).
4. **Separate the two different problems.** "Fast feedback for developers" and "fully reproducible,
   scanned, signed release builds" have different requirements. Optimising one pipeline for both is why
   many teams have a slow inner loop. A fast dev path with cache mounts and a slower, stricter release
   path is a legitimate design.
5. **Set a budget and alert on it.** Build time regresses silently unless someone watches it. Treat it
   as an SLO with an owner.
6. **Know when to stop.** Beyond a point, further build optimisation costs more than it returns.

**What the interviewer is testing**: Whether you convert a technical complaint into a cost model, find
the structural cause rather than the local one, and know when to stop optimising.

---

### Q21. How would you prevent secrets from ever reaching a container image, as a systemic control rather than a guideline?

**Answer**: Guidelines do not work; this needs layered, enforced controls.

- **Prevention at authoring time**: scaffolding templates with a correct `.dockerignore`, BuildKit secret
  mounts as the documented and demonstrated pattern, and a `pre-commit` hook that blocks obvious secret
  patterns.
- **Prevention at build time**: CI lints the Dockerfile (hadolint) and fails on `ENV`/`ARG` names
  matching secret-like patterns. The build runner never has standing credentials; it uses short-lived
  OIDC-federated tokens, so even a leaked build log has nothing durable in it.
- **Detection after build**: scan the built image's layers and config for secrets (trufflehog, gitleaks
  against the extracted filesystem) as a CI gate, before push.
- **Detection in the registry**: continuous scanning of what is already published, because images built
  before the gate existed are still in the registry.
- **Containment**: registries with restricted read access, so a leaked image is not a public leak. Short
  credential lifetimes everywhere, so the blast radius of any leak has a time bound.
- **Response**: a documented rotation runbook. The critical cultural point is that *an image cannot be
  un-leaked*. Deleting a tag does not delete pulled copies, cached layers or forks. The response to a
  secret in an image is always rotate-first.
- **Measurement**: track time-to-rotate as an incident metric.

**The systemic framing**: the goal is not "developers do not make mistakes." It is "a mistake is caught
before publication, and if it is not, the credential expires quickly and rotation is routine."

---

### Q22. An auditor asks: "prove to me what is inside the image running in production, and that it has not been tampered with." What does your architecture need?

**Answer**: Four capabilities, which need to be designed in rather than retrofitted.

1. **Identity**: every image is referenced by digest in deployment manifests, not by a mutable tag. Tags
   are for humans; digests are the identity. Without this, the question is literally unanswerable.
2. **Contents**: an SBOM generated at build time and stored as an attestation attached to the image
   digest, so you can enumerate every package and version. This is also what turns a CVE announcement
   into a database query instead of a fleet-wide investigation.
3. **Provenance**: a signed build attestation (SLSA provenance) recording which source commit, which
   builder, and which parameters produced that digest. The auditor's "has it been tampered with" question
   is answered by signature verification, not by trust in the registry.
4. **Enforcement**: admission control that refuses to run an image whose signature does not verify or
   whose provenance does not meet policy. An unenforced policy proves nothing.

Supporting requirements: immutable tags and retention policy in the registry so the artifact still exists
when asked about; append-only build logs; and a transparency log (Rekor) if you need non-repudiation.

**The architect's caveat worth voicing**: this only holds if the build system itself is trustworthy.
Ephemeral, isolated builders with no standing credentials and no developer shell access are part of the
control, because a signature produced by a compromised builder proves nothing. Signing without build
isolation is theatre.
