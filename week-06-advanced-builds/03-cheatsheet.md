# Week 06 Cheatsheet - Advanced Builds

## Building

```bash
docker build -t app:1.0 .                          # last stage
docker build --target test -t app:test .           # one stage and its dependencies
docker build -f path/Dockerfile ./context          # Dockerfile outside the context
docker build -f - ./context < Dockerfile           # Dockerfile on stdin
docker build --progress=plain .                    # full log, including RUN output
docker build --build-arg APP_VERSION=1.2.3 .
docker build --secret id=npmrc,src=$HOME/.npmrc .  # build secret, never in a layer
docker build --no-cache-filter test .              # re-run one stage (also empties its cache mounts)
docker build --no-cache .                          # re-run everything (also empties cache mounts)
```

## Inspecting images

```bash
docker image inspect -f '{{.Size}}' IMG                    # compressed size, bytes
docker image inspect -f '{{len .RootFS.Layers}}' IMG       # layer count
docker image inspect -f '{{.Config.User}}' IMG             # empty = root
docker image inspect -f '{{json .Config.Cmd}} {{json .Config.Entrypoint}}' IMG
docker history IMG                                         # bytes added per instruction
docker run --rm --entrypoint sh IMG -c 'ls node_modules | wc -l'
docker buildx imagetools inspect node:24-alpine            # index and platforms, from the registry
docker buildx imagetools inspect node:24-alpine --format '{{json .Manifest.Digest}}'   # digest to pin
docker buildx imagetools inspect IMG --raw                 # the raw index or manifest JSON
```

## Scanning without the Docker socket

```bash
docker save -o img.tar IMG
docker run --rm -v w6-trivy-cache:/root/.cache -v "$PWD:/scan" aquasec/trivy:0.77.0 \
  image --input /scan/img.tar --scanners vuln                         # everything
#   --severity HIGH,CRITICAL      only those
#   --ignore-unfixed              only findings with a fix available
#   --format json                 machine-readable; PkgPath says where each finding lives
#   --list-all-pkgs               the inventory the scanner built
```

## Multi-stage patterns

```dockerfile
# syntax=docker/dockerfile:1
ARG NODE_IMAGE=node:24-alpine@sha256:...        # global ARG: usable in FROM lines

FROM ${NODE_IMAGE} AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --omit=dev

FROM ${NODE_IMAGE} AS prod
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY package.json server.js ./
USER node
CMD ["node", "server.js"]
```

```dockerfile
# Static Go binary on scratch
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod go.sum* ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY . .
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 go build -trimpath -tags timetzdata -ldflags "-s -w" -o /out/app .

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/app /app
USER 65532:65532
HEALTHCHECK CMD ["/app", "healthcheck"]
ENTRYPOINT ["/app"]
```

## `RUN --mount` types

| Mount | Example | Use |
| --- | --- | --- |
| `cache` | `--mount=type=cache,target=/root/.npm,sharing=locked` | Package and compiler caches |
| `bind` | `--mount=type=bind,source=go.mod,target=go.mod` | Read context files without a `COPY` layer |
| `secret` | `--mount=type=secret,id=npmrc,target=/root/.npmrc` | Credentials during one step |
| `ssh` | `--mount=type=ssh` with `docker build --ssh default` | Cloning private repositories |
| `tmpfs` | `--mount=type=tmpfs,target=/tmp` | Scratch space that never touches a layer |

Common cache targets: npm `/root/.npm`, pnpm `/root/.local/share/pnpm/store`, pip `/root/.cache/pip`,
Go `/go/pkg/mod` and `/root/.cache/go-build`, Maven `/root/.m2`, apt `/var/cache/apt` and `/var/lib/apt`
(remove `/etc/apt/apt.conf.d/docker-clean` first, or apt deletes its cache).

## Multi-platform

```bash
docker buildx ls                                             # builders and their platforms
docker buildx create --name multi --driver docker-container --driver-opt network=host --bootstrap
docker buildx build --builder multi --platform linux/amd64,linux/arm64 -t REG/app:1.0 --push .
docker buildx build --builder multi --platform linux/arm64 -o type=cacheonly .   # build, keep nothing
docker run --rm --platform linux/arm64 REG/app:1.0           # run another platform (emulated)
docker buildx rm multi
docker run --privileged --rm tonistiigi/binfmt --install all # Linux: register QEMU emulators
```

```dockerfile
FROM --platform=$BUILDPLATFORM golang:1.27 AS build
ARG TARGETOS TARGETARCH                                      # must be declared in the stage
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /out/app .
```

## Local registry

```bash
docker run -d --name registry -p 127.0.0.1:5000:5000 registry:3   # loopback only: no auth
curl -s http://127.0.0.1:5000/v2/_catalog
curl -s http://127.0.0.1:5000/v2/week06-hello/tags/list
```

## Cache housekeeping

```bash
docker buildx du                                    # build cache usage
docker buildx du --verbose                          # per record, including cache mounts
docker builder prune --filter type=exec.cachemount  # remove only cache mounts
docker builder prune                                # remove unused build cache
```

## Gotchas

| Gotcha | Consequence |
| --- | --- |
| Stage referenced by number (`--from=0`) | Breaks when a stage is added |
| `ARG` before `FROM` used inside a stage | Empty unless re-declared in the stage |
| Prod stage not last | `docker build .` builds the wrong target |
| `CMD npm test` | Not a gate; the build succeeds with failing tests |
| `docker build .` in CI | Skips the test stage entirely |
| cgo enabled on scratch | `no such file or directory` |
| `USER nonroot` on scratch | Cannot resolve the name; use a UID |
| Build on Alpine, run on distroless | musl-built native modules fail on glibc |
| `docker image ls` sizes | Disk usage on the containerd store, not pull size |
| Raw CVE counts across distributions | Different reporting policies |
| Tag pin without a bot | Silently stale base |
| `--no-cache` while measuring cache mounts | Mounts are emptied |
| `npm cache clean` after a cached install | Empties the mount |
| No `--platform=$BUILDPLATFORM` in the build stage | Compiler runs under emulation |
| `TARGETARCH` not declared in the stage | Every platform gets the builder's architecture |
| Registry published on all interfaces | Unauthenticated pushes from the network |
