# Exercise 5 - Explanation

## The run

```
builder platforms: linux/amd64, linux/amd64/v2, linux/amd64/v3, linux/arm64, linux/riscv64, linux/ppc64le, linux/s390x, linux/386, linux/arm/v7, linux/arm/v6
== build time, cache disabled (2 runs each, ms) ==
  Dockerfile.emulated  linux/amd64  7447 7204
  Dockerfile.emulated  linux/arm64  102837 103425
  Dockerfile.cross     linux/amd64  10140 8233
  Dockerfile.cross     linux/arm64  7419 7363
== push both platforms, then inspect the manifest list ==
  Name:      localhost:5000/week06-hello:1.0
  MediaType: application/vnd.oci.image.index.v1+json
  Digest:    sha256:394618db7b2ccd7f91a8a2773c011de68806f55e54ceccdaaf1a988d183ec1cf

  Manifests:
    Name:        localhost:5000/week06-hello:1.0@sha256:76559fd7...
    MediaType:   application/vnd.oci.image.manifest.v1+json
    Platform:    linux/amd64

    Name:        localhost:5000/week06-hello:1.0@sha256:36c4790f...
    MediaType:   application/vnd.oci.image.manifest.v1+json
    Platform:    linux/arm64

    Name:        localhost:5000/week06-hello:1.0@sha256:9db04025...
    Platform:    unknown/unknown
    Annotations:
      vnd.docker.reference.digest: sha256:76559fd7...
      vnd.docker.reference.type:   attestation-manifest

    Name:        localhost:5000/week06-hello:1.0@sha256:e816488e...
    Platform:    unknown/unknown
    Annotations:
      vnd.docker.reference.digest: sha256:36c4790f...
      vnd.docker.reference.type:   attestation-manifest
== run each platform from the registry ==
  linux/amd64 -> "arch":"amd64"
  linux/arm64 -> "arch":"arm64"
```

## Emulated versus cross-compiled

| Dockerfile | amd64 | arm64 |
| --- | --- | --- |
| `Dockerfile.emulated` | 7.3 s | **103 s** |
| `Dockerfile.cross` | 8.2 to 10.1 s | **7.4 s** |

The emulated arm64 build was **14 times slower**. Without `--platform=$BUILDPLATFORM`, the build stage
for arm64 uses the arm64 `golang` image, so the Go compiler itself runs as arm64 code, translated
instruction by instruction by QEMU on an amd64 CPU. Compilers are CPU-bound, which is the worst case for
emulation.

`Dockerfile.cross` changes two lines:

```dockerfile
FROM --platform=$BUILDPLATFORM golang:1.27 AS build
ARG TARGETOS TARGETARCH
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build ...
```

The build stage now always runs natively on the builder's platform, and the Go toolchain produces an
arm64 binary as an ordinary output. Only the final stage is per-platform, and it only copies files, so
nothing executes under emulation. The arm64 build costs the same as the amd64 one.

`BUILDPLATFORM`, `TARGETPLATFORM`, `TARGETOS`, `TARGETARCH` and `TARGETVARIANT` are set automatically by
BuildKit, but they must be declared with `ARG` inside a stage to be visible there.

## The manifest list

The tag points to an **OCI image index** (a "manifest list"), not to an image. The index lists one image
manifest per platform plus, here, two **attestation manifests** (`unknown/unknown`), which hold the
provenance BuildKit attaches by default and refer to the image they describe through
`vnd.docker.reference.digest`. Week 08 adds SBOMs to these attestations and signs them.

A client pulling `week06-hello:1.0` reads the index, picks the entry matching its own platform, and pulls
only that image's layers. `--platform` overrides the choice, which is how the arm64 image ran here.

**How the arm64 container ran on an amd64 machine**: Docker Desktop registers QEMU user-mode emulators
with the kernel's `binfmt_misc` mechanism. When the kernel is asked to execute an arm64 binary, it hands it
to `qemu-aarch64`, transparently. The same mechanism is what made the emulated build possible. On a Linux
host you install it with `docker run --privileged --rm tonistiigi/binfmt --install all`.

## Why a docker-container builder and a registry

- The default `docker` driver builds into the engine's image store. Unless the engine uses the containerd
  image store, it cannot hold an image index at all, and it cannot push a multi-platform build in one
  step. A `docker-container` builder runs BuildKit in its own container and can export multi-platform
  results directly to a registry.
- `--driver-opt network=host` puts that builder container on the host's network, so `localhost:5000`
  reaches the registry. BuildKit and the Docker Engine both allow plain HTTP for `localhost` registries;
  any other registry needs TLS or explicit insecure-registry configuration.
- The registry is published on `127.0.0.1` only: it has no authentication.

## Where cross-compilation does not work

Cross-compiling needs a toolchain that can target another architecture without running on it. Go and
Rust (with the right linker) can; so can .NET and Java, whose outputs are architecture-independent.

**Node.js `npm ci` cannot be cross-compiled** in this way: most packages are architecture-independent
JavaScript, but native addons (`bcrypt`, `sharp`, `better-sqlite3`) compile C or C++ with `node-gyp` for
the platform they run on, or download a prebuilt binary for it. Running `npm ci` on amd64 produces amd64
native modules. The options are to emulate only that step, to use packages that ship prebuilt binaries
for every platform, to cross-compile with a cross toolchain (`npm_config_arch` plus a cross compiler,
which is fragile), or to build each platform on a **native** builder (an arm64 CI runner, or a remote
BuildKit node), which is the fastest and most reliable option for anything heavy.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Build stage without `--platform=$BUILDPLATFORM` | Builds 10 to 20 times slower for other platforms | Cross-compile in a native build stage |
| `ARG TARGETARCH` missing in the stage | Empty `GOARCH`, so every platform gets an amd64 binary | Declare it inside the stage |
| cgo left on while cross-compiling | Linker errors, or a binary for the wrong architecture | `CGO_ENABLED=0`, or a cross C toolchain |
| `--load` with several platforms on the docker driver | Error, or only one platform loaded | Push to a registry, or use the containerd image store |
| Testing only on amd64 | arm64 users find the bugs | Run the arm64 image under emulation in CI |
| Publishing a registry on `0.0.0.0` | Anyone on the network can push images | `127.0.0.1`, or authentication and TLS |
