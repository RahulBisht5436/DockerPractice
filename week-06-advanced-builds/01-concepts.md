# Week 06 Concepts - Advanced Builds

## 1. The plain-English version

Think of building an image as making furniture.

- A **single-stage build** is a workshop that is shipped to the customer along with the chair: the saw,
  the glue, the offcuts and the sawdust all arrive in the van.
- A **multi-stage build** builds the chair in the workshop, then carries **only the chair** into a clean
  showroom, and ships the showroom. The workshop is thrown away.
- A **base image** is the empty showroom you start with. Some come furnished with tools you will never use
  (a shell, a package manager); some are bare walls (`scratch`). Someone has to repaint the walls when the
  paint is found to be toxic: that is patching, and it depends on who supplied the showroom.
- A **cache mount** is a cupboard in the workshop that survives between jobs: the next job does not have
  to buy screws again. It never goes in the van.
- A **multi-platform image** is one catalogue entry with a chair for each kind of floor. The customer gets
  the one that fits theirs.

```mermaid
graph LR
    subgraph build["build stages (discarded)"]
        B["golang:1.27<br/>317 MB<br/>compiler, sources, caches"]
    end
    subgraph runtime["final stage (shipped)"]
        R["scratch<br/>3.35 MB<br/>/hello + CA bundle"]
    end
    B -- "COPY --from=build /out/hello" --> R
    C[("cache mount<br/>/root/.cache, /root/.npm<br/>kept on the builder")] -.-> B
```

## 2. Multi-stage builds

Every `FROM` starts a new **stage** with a fresh filesystem. A later stage can copy files out of an
earlier one; nothing else crosses over. Only the last stage (or the one you name with `--target`)
becomes the image.

```dockerfile
FROM golang:1.27 AS build           # stage named "build"
WORKDIR /src
COPY go.mod *.go ./
RUN CGO_ENABLED=0 go build -o /out/hello .

FROM scratch                        # a new, empty filesystem
COPY --from=build /out/hello /hello # the only thing that crosses over
ENTRYPOINT ["/hello"]
```

Rules worth memorising:

- **Name your stages** (`AS build`) and copy by name. `--from=0` works and breaks the day someone adds a
  stage at the top.
- `COPY --from` can also name an **image**: `COPY --from=nginx:1.29-alpine /etc/nginx/nginx.conf ./`.
- **`ARG` before the first `FROM`** is global, but only usable in `FROM` lines. To use it inside a stage,
  declare it again (`ARG NODE_IMAGE`) in that stage.
- **Each stage has its own cache.** Changing the runtime stage does not rebuild the build stage.
- **Secrets used in a build stage can still leak** if you copy the file that contains them, or if the
  build stage is pushed (with `--target`, or as a cache export). Use secret mounts (section 9) instead of
  relying on the stage being thrown away.

**What multi-stage saves depends entirely on what the runtime does not need.** Measured this week:

| App | Build needs | Runtime needs | Saving |
| --- | --- | --- | --- |
| Go service (ex. 2) | Go toolchain, 317 MB | One static binary | 99 % |
| Node API, no build step (ex. 1) | npm, `package-lock.json` | Node, `node_modules`, source | Under 1 % |

A Node or Python app with a real build step (TypeScript compilation, a frontend bundle, native modules
needing `gcc`) sits in between, usually saving hundreds of megabytes. An interpreted app with no build
step saves almost nothing, because the runtime stage still needs the runtime.

## 3. Targets, and how BuildKit chooses what to build

```dockerfile
FROM node:24-alpine AS base
FROM base AS deps-dev       # npm ci
FROM base AS deps-prod      # npm ci --omit=dev
FROM deps-dev AS dev        # node --watch
FROM deps-dev AS test       # RUN npm test
FROM node:24-alpine AS prod # COPY --from=deps-prod ... (last: the default)
```

`docker build --target test .` builds `test` and the stages it depends on. BuildKit resolves the
Dockerfile into a **dependency graph** and builds only what the target needs, in parallel where stages are
independent. Measured in exercise 3: the default build ran `base`, `deps-prod` and `prod`, and never
installed devDependencies or ran a test.

Three design rules follow:

1. **Put the production stage last**, so `docker build .` produces it.
2. **Build production from a production-only dependency stage**, never from the development one plus a
   cleanup step. Then test tooling cannot reach production by mistake.
3. **Tests in a `RUN` step are a gate only for the target that contains them.** `docker build .` skips
   them. CI must build the test target explicitly, or the production stage must depend on it.

## 4. Measuring images properly

| Measure | Command | Meaning |
| --- | --- | --- |
| Compressed size | `docker image inspect -f '{{.Size}}' IMG` | What a registry stores and a pull downloads |
| Disk usage | `docker image ls`, `docker system df -v` | Local storage, including shared layers |
| Layers | `docker image inspect -f '{{len .RootFS.Layers}}' IMG` | Filesystem layers (metadata instructions add none) |
| Layer contents | `docker history IMG`, or the `dive` tool | Which instruction added which bytes |
| Who runs it | `docker image inspect -f '{{.Config.User}}' IMG` | Empty means root |

On Docker Desktop with the **containerd image store** (the default for new installations), `docker image
ls` reports disk usage, which counts both the compressed blobs and the unpacked filesystem; the classic
image store reported the uncompressed size. The same 3.35 MB image showed as 11.2 MB in `docker image ls`.
Report the compressed size when comparing images, and say which number you used.

**Layer count** matters less than people think: it affects pull parallelism and cache granularity more
than size. The distroless Node base has 19 layers by design, and is smaller than Alpine.

Sizes in the base image table below are compressed linux/amd64 sizes read from the registry manifests on
2026-12-08 (the sum of each manifest's layer sizes).

## 5. Choosing a base image

| Family | Example | Compressed size (measured) | libc | Shell / package manager | Patched by |
| --- | --- | --- | --- | --- | --- |
| Full Debian | `node:24` | 410.6 MB | glibc | Yes / apt | Docker Official Images, on Debian's schedule |
| Slim Debian | `node:24-bookworm-slim` | 81.2 MB | glibc | Yes / apt | Same |
| Alpine | `node:24-alpine` | 62.8 MB | musl | Yes / apk | Same, on Alpine's schedule |
| Distroless | `gcr.io/distroless/nodejs24-debian12` | 52.7 MB | glibc | No / no | Google |
| Static distroless | `gcr.io/distroless/static-debian12` | 0.7 MB | none | No / no | Google |
| Scratch | `scratch` | 0 | none | No / no | You |
| Hardened | Docker Hardened Images, Chainguard | Varies, minimal | Either | Usually no | The vendor, with a patch SLA |

How to choose:

- **libc must match between build and runtime.** Native modules or binaries compiled against glibc do not
  run on musl (Alpine) and vice versa. Build on Debian if you run on distroless.
- **musl is not glibc.** Most software works, but DNS resolution behaviour, thread stack sizes, locale
  support and performance of some allocators differ. If something works on Debian and fails on Alpine,
  suspect musl first.
- **No shell is a real security and operational trade-off.** It removes a whole class of "attacker gets a
  shell" follow-ups and makes debugging harder. `docker debug`, or a debugging sidecar that shares the
  container's namespaces, replaces `docker exec sh`.
- **Who patches it, and how fast, matters more than the size.** A base image is a dependency you inherit
  vulnerabilities from. Hardened images exist because many teams want someone contractually responsible
  for that.

## 6. `scratch`, and what it does not have

`scratch` is an empty filesystem. A program that works on your laptop can fail there in four ways
(exercise 2):

| Missing | Symptom | Fix |
| --- | --- | --- |
| A dynamic loader and libc | `exec /hello: no such file or directory` | A static binary: `CGO_ENABLED=0` for Go |
| CA certificates | `x509: certificate signed by unknown authority` | `COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/` |
| Time zone data | `unknown time zone Asia/Kolkata` (UTC still works) | `-tags timetzdata`, or copy `/usr/share/zoneinfo` |
| `/etc/passwd` | Runs as root; `USER nonroot` cannot be resolved | `USER 65532:65532` (numeric) |

Also missing: `/tmp`, a shell for `HEALTHCHECK CMD` in shell form, and every debugging tool. A static
binary can implement its own health check (`HEALTHCHECK CMD ["/hello", "healthcheck"]`).

`gcr.io/distroless/static` is `scratch` with those gaps filled (certificates, zoneinfo, a `nonroot` user,
`/tmp`) for about half a megabyte more. Use it by default for static binaries; use `scratch` when you
want to account for every byte.

## 7. Reading a vulnerability scan

A scanner (Trivy, Docker Scout, Grype) builds an inventory of the packages it can identify in the image:
OS packages from the package database, and language packages from manifests such as `package.json` or
`go.mod` metadata in binaries. It then matches those against vulnerability databases. Four things follow,
all measured in exercise 1:

1. **Find where findings live before acting on them.** All 26 findings in `node:24-alpine` were in npm's
   own bundled dependencies, which the application never runs. Removing npm from the runtime stage made
   the count zero.
2. **Distributions report differently.** Debian's tracker lists vulnerabilities without fixes, many of
   them rated not worth fixing; Alpine's lists only fixed ones. A distroless image showed 101 findings,
   36 fixable; the Alpine one 26, all fixable. Compare **fixable** counts, and judge **reachability**.
3. **A scanner only sees what it can identify.** No variant's scan included the Node.js runtime itself,
   because it is installed from a tarball, not a package. A binary copied in with `COPY --from` is
   invisible the same way. A clean scan is not proof of no vulnerabilities.
4. **Results change daily** as databases update. Scan in CI on every build and on a schedule for images
   already deployed, not once.

Run scanners without giving them the Docker socket: `docker save` the image to a tarball and scan the
file (`trivy image --input img.tar`). A container with the socket can control the host's Docker daemon,
which is root-equivalent (Week 07).

## 8. Pinning and keeping current

| Reference | Example | Reproducible | Gets fixes |
| --- | --- | --- | --- |
| Floating major tag | `node:24-alpine` | No | Yes, silently |
| Exact version tag | `node:24.23.0-alpine3.25` | Mostly: tags can be re-pushed | No |
| Digest | `node:24-alpine@sha256:c20202e3...` | Yes: content-addressed | No |

**Pin by digest, and let a bot move the pin.** The digest makes every build use exactly the same base; the
tag beside it documents intent and tells the bot what to track:

```dockerfile
FROM node:24-alpine@sha256:c20202e30389495313c0525dea9595a486ff2b09dda6bdf40bf95706e2498a54
```

Renovate (`"extends": ["config:recommended", "docker:pinDigests"]`) and Dependabot (the `docker` package
ecosystem) open a pull request when the tag moves to a new digest, so every base image update is a
reviewed, tested, revertible change. Get the current digest with:

```bash
docker buildx imagetools inspect node:24-alpine --format '{{json .Manifest.Digest}}'
```

Exercise 1's starter showed why: `node:20.18-alpine`, pinned to a minor version, had frozen on a base with
157 findings, 4 of them critical. The image had not changed; the world had.

## 9. BuildKit mounts in `RUN`

`RUN --mount` attaches something to one step without putting it in a layer.

**Cache mounts** keep a tool's cache on the builder between builds:

```dockerfile
RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --omit=dev
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build go build -o /out/app .
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked apt-get update && apt-get install -y gcc
```

What exercise 4 measured, which is more modest than most tutorials:

- A cache mount saves **downloads** (and, for compilers, **compilation**), not extraction or the fixed
  cost of a build. On a fast connection, a 259-package npm install went from 8.4 to 7.5 seconds, and an
  83-package one did not change.
- **`--no-cache` and `--no-cache-filter` empty the cache mount** on BuildKit v0.29: the build ran with an
  empty cache, and the next normal build found it empty too.
- Cache mounts are **local to one builder**. Fresh CI runners start empty; CI needs exported layer caches
  instead (Week 08).
- They never reach the image (the image size was identical with and without), and a cleanup command
  like `npm cache clean` defeats them.
- Prove the cache is used before measuring it: an install with `RUN --network=none` and `--offline`
  succeeds only from a populated cache.

**Bind mounts** expose files from the context (or another stage) to one step, without a `COPY` layer:

```dockerfile
RUN --mount=type=bind,source=package.json,target=package.json \
    --mount=type=bind,source=package-lock.json,target=package-lock.json \
    npm ci --omit=dev
```

**Secret mounts** give one step a credential that never enters a layer, the history or the cache key:

```dockerfile
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci
```

```bash
docker build --secret id=npmrc,src=$HOME/.npmrc .
```

This is the correct replacement for the `ARG NPM_TOKEN` pattern that Week 02 showed leaking into the
image history.

## 10. Multi-platform images

An image reference can point to an **image index** (also called a manifest list): a small JSON document
listing one image manifest per platform. A client pulls the index, picks the entry for its own OS and
CPU architecture, and pulls only that image's layers.

```
localhost:5000/week06-hello:1.0   (application/vnd.oci.image.index.v1+json)
├── linux/amd64     sha256:76559fd7...   image manifest
├── linux/arm64     sha256:36c4790f...   image manifest
├── unknown/unknown sha256:9db04025...   attestation for linux/amd64 (provenance)
└── unknown/unknown sha256:e816488e...   attestation for linux/arm64
```

The `unknown/unknown` entries are attestations BuildKit adds by default (provenance now; SBOMs and
signatures in Week 08). Clients ignore them when choosing what to run.

Building one requires a builder that can produce an index:

- The **default `docker` driver** builds into the engine. With the classic image store it can hold only
  one platform per tag; with the containerd image store it can hold an index.
- A **`docker-container` builder** (`docker buildx create --driver docker-container`) runs BuildKit in a
  container and pushes multi-platform results directly to a registry.
- **Remote and cloud builders** run BuildKit on other machines, including native arm64 nodes.

## 11. Emulation versus cross-compilation

Three ways to produce an arm64 image on an amd64 machine:

| Approach | How | Measured (arm64, ex. 5) | Works for |
| --- | --- | --- | --- |
| Emulation | QEMU runs arm64 code via the kernel's `binfmt_misc` | 103 s | Everything, slowly |
| Cross-compilation | Build stage on `$BUILDPLATFORM`, toolchain targets `$TARGETARCH` | 7.4 s | Go, Rust, .NET, Java, static assets |
| Native builder | An arm64 machine builds the arm64 image | Native speed | Everything, at the cost of a second builder |

The cross-compiling pattern:

```dockerfile
FROM --platform=$BUILDPLATFORM golang:1.27 AS build
ARG TARGETOS TARGETARCH
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /out/app .

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/app /app
```

BuildKit sets `BUILDPLATFORM`, `TARGETPLATFORM`, `TARGETOS`, `TARGETARCH` and `TARGETVARIANT` for each
platform being built; declare them with `ARG` in the stage that uses them. The final stage is still
per-platform, but it only copies files, so nothing runs under emulation.

Ecosystems with native code compiled at install time (npm packages with `node-gyp` addons, Python wheels
built from source) cannot simply cross-compile that step. Emulate just that step, use packages with
prebuilt binaries for every platform, or use native builders.

## 12. Summary

| Concept | One line |
| --- | --- |
| Multi-stage | Ship the output, not the workshop; saves what the runtime does not need |
| `--target` | Builds only the stages the target depends on |
| Prod stage | Last, built from production-only dependencies |
| Test stage | `RUN` the tests; a gate only for builds of that target |
| Image size | Report compressed size; `docker image ls` may show disk usage |
| Base image | Choose by libc, tooling, size and who patches it |
| `scratch` | Static binary, CA bundle, zoneinfo, numeric `USER` |
| Scans | Find where findings live; compare fixable counts; know what is invisible |
| Pinning | Digest plus a bot that bumps it |
| Cache mounts | Save downloads and compilation on one builder; emptied by `--no-cache` |
| Secret mounts | The only safe way to use a credential during a build |
| Multi-platform | One index, one image per platform |
| Cross-compilation | Build natively, target another architecture; 14 times faster than emulation here |

Week 07 takes these images and makes them safe to **run**: non-root everywhere, read-only filesystems,
dropped capabilities, resource limits, health checks and runtime secrets.
