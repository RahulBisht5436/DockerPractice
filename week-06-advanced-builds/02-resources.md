# Week 06 Resources - Advanced Builds

## Videos

### 1. Give me 15 minutes and I'll Fix Your Dockerfiles Forever
- **Channel**: DevOps Toolbox
- **Link**: https://www.youtube.com/watch?v=aZ_y2M2OuEA
- **Level**: Beginner to intermediate
- **Why**: A fast, practical pass through `.dockerignore`, layer ordering and multi-stage builds, ending
  with a Go service going from 272 MB to about 11 MB. Watch it before exercise 2.
- **One thing to carry with you**: the dramatic numbers come from a compiled language. Exercise 1 shows
  how much less multi-stage does for an interpreted app with no build step, and why.

### 2. Arm, M1, and Docker in 2021: DevOps and Docker Live Show (Ep 106)
- **Channel**: Bret Fisher
- **Link**: https://www.youtube.com/watch?v=dki_uM6rSQ4
- **Level**: Intermediate
- **Why**: A long-form live discussion of building for arm64 with `buildx`, emulation, and what changed
  when Apple Silicon and Graviton made arm64 mainstream. Some tooling details have moved on since 2021, but
  the reasoning about emulation versus native builders has not. Watch the buildx segments before
  exercise 5.

### Also useful
- **Automate your Docker Build/Test/Deploy pipelines!**, Bret Fisher:
  https://www.youtube.com/watch?v=aZzV6X7XhyI (QEMU and buildx in CI; a preview of Week 08).

## Official documentation (read these properly)

| Topic | Link |
| --- | --- |
| Multi-stage builds | https://docs.docker.com/build/building/multi-stage/ |
| Multi-platform builds | https://docs.docker.com/build/building/multi-platform/ |
| Build variables, including `BUILDPLATFORM` and `TARGETARCH` | https://docs.docker.com/build/building/variables/ |
| Optimizing builds with cache (cache mounts, bind mounts) | https://docs.docker.com/build/cache/optimize/ |
| Cache invalidation | https://docs.docker.com/build/cache/invalidation/ |
| Build cache garbage collection | https://docs.docker.com/build/cache/garbage-collection/ |
| Build secrets | https://docs.docker.com/build/building/secrets/ |
| Base images and `scratch` | https://docs.docker.com/build/building/base-images/ |
| Build drivers (`docker`, `docker-container`, remote) | https://docs.docker.com/build/builders/drivers/ |
| Exporters (`type=image`, `type=registry`, `type=cacheonly`) | https://docs.docker.com/build/exporters/ |
| Dockerfile reference (`RUN --mount`, `COPY --from`, `ARG`) | https://docs.docker.com/reference/dockerfile/ |
| `docker buildx build` reference | https://docs.docker.com/reference/cli/docker/buildx/build/ |
| `docker buildx imagetools inspect` | https://docs.docker.com/reference/cli/docker/buildx/imagetools/inspect/ |
| Building best practices | https://docs.docker.com/build/building/best-practices/ |
| The containerd image store | https://docs.docker.com/engine/storage/containerd/ |
| Docker Hardened Images | https://docs.docker.com/dhi/ |
| Docker Scout | https://docs.docker.com/scout/ |

The three to read end to end are **Multi-stage builds**, **Multi-platform builds** and **Optimizing
builds with cache**. Read **Build secrets** too: it is the fix for Week 02's leaked token.

## Beyond Docker

| Topic | Link | Why |
| --- | --- | --- |
| Distroless images | https://github.com/GoogleContainerTools/distroless | What each image contains, the `nonroot` and `debug` tags |
| Trivy | https://trivy.dev/latest/docs/ | Scanning images, filesystems and SBOMs; `--ignore-unfixed` |
| Trivy source | https://github.com/aquasecurity/trivy | Release notes and supported ecosystems |
| Go `time/tzdata` | https://pkg.go.dev/time/tzdata | Embedding the time zone database, exercise 2 |
| Renovate for Docker | https://docs.renovatebot.com/docker/ | Digest pinning and automated base image updates |
| Dependabot ecosystems | https://docs.github.com/en/code-security/dependabot/ecosystems-supported-by-dependabot/supported-ecosystems-and-repositories | The `docker` ecosystem for base image updates |
| CNCF Distribution (the registry) | https://distribution.github.io/distribution/ | The `registry:3` image used in exercise 5 |

## Suggested media diet for this week

1. DevOps Toolbox's video (15 minutes), before exercise 2.
2. The **Multi-stage builds** page (15 minutes), before exercise 3.
3. The **Optimizing builds with cache** page (15 minutes), before exercise 4.
4. The **Multi-platform builds** and **Build variables** pages (25 minutes), before exercise 5.
5. The distroless README (10 minutes), after exercise 1.

Everything else is reference material for when you need it.
