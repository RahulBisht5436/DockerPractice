# Course Plan - 8 Weeks of Docker

This is the map for the whole course. Weeks 01 to 06 are written; this document fixes the scope of
every week so that every forward reference in the earlier weeks ("Week 07 covers this") lands
somewhere real, and so that each week builds on artefacts produced by the one before.

## Design rules every week follows

1. **Same shape every week.** `README.md`, `01-concepts.md`, `02-resources.md`, `03-cheatsheet.md`,
   `interview-questions.md`, `exercises/` and `solutions/`. A learner who has finished one week knows
   where everything is in the next.
2. **Plain English first, then the technical layer.** Every concepts file opens with an analogy and a
   mental-model diagram before the precise mechanics.
3. **Exercises have acceptance criteria and self-check commands.** "It seems to work" is never the bar.
4. **At least one measurement exercise per week.** Learners record real numbers before and after a
   change, and the solutions contain numbers measured on a real engine.
5. **At least one diagnosis exercise per week.** Something is broken on purpose; the deliverable is a
   precise root-cause sentence, not just a fix.
6. **Interview questions at three levels**: junior/mid, senior, architect/staff.
7. **Security and failure modes are taught in the week they arise**, not deferred to a security chapter.
   Week 07 consolidates and enforces them; it does not introduce them for the first time.
8. **Commands work in PowerShell and bash.** Where they differ, both are shown.

## The arc

```mermaid
graph LR
    W1["01 Foundations<br/>run, inspect, debug"] --> W2["02 Images<br/>Dockerfiles, cache"]
    W2 --> W3["03 Data<br/>volumes, mounts, backups"]
    W3 --> W4["04 Networking<br/>DNS, ports, isolation"]
    W4 --> W5["05 Compose<br/>multi-service apps"]
    W5 --> W6["06 Advanced builds<br/>multi-stage, base images, multi-arch"]
    W6 --> W7["07 Production<br/>security, limits, health, observability"]
    W7 --> W8["08 CI/CD + capstone<br/>pipeline, registry, signing"]
```

Weeks 03 and 04 are deliberately done with plain `docker run` before Compose arrives in Week 05. A
learner who has wired volumes and networks by hand understands exactly what each line of a Compose file
does, rather than treating it as magic YAML.

## Status

| Week | Folder | Status |
| --- | --- | --- |
| 01 | [week-01-foundations](week-01-foundations/README.md) | Written |
| 02 | [week-02-images-and-dockerfiles](week-02-images-and-dockerfiles/README.md) | Written |
| 03 | [week-03-data-and-storage](week-03-data-and-storage/README.md) | Written |
| 04 | [week-04-networking](week-04-networking/README.md) | Written |
| 05 | [week-05-docker-compose](week-05-docker-compose/README.md) | Written |
| 06 | [week-06-advanced-builds](week-06-advanced-builds/README.md) | Written |
| 07 | [week-07-production-and-security](week-07-production-and-security/README.md) | Written |
| 08 | [week-08-cicd-and-capstone](week-08-cicd-and-capstone/README.md) | Written |

---

## Week 03 - Data and Storage

> "Why did my containerized Postgres lose everything?"

**Outcomes**

1. Explain why the container writable layer is disposable, and what survives `stop`, `rm` and `run`.
2. Choose correctly between named volumes, bind mounts and tmpfs, and justify the choice.
3. Explain the `VOLUME` instruction and the anonymous-volume trap it creates.
4. Diagnose and fix `EACCES` permission errors for non-root containers writing to mounts.
5. Use bind mounts for a live-reload development loop without the `node_modules` shadowing bug.
6. Back up and restore a volume, and explain why a file copy of a live database is not a backup.

**Exercises**

1. The writable layer is disposable: prove what survives `stop` and `rm`, then fix it with a named volume.
2. Postgres persistence: the anonymous-volume trap, the "password env var is ignored" trap, and the
   wrong-mount-path trap.
3. Bind mounts for development (measurement): live reload, `node_modules` shadowing, and bind mount
   versus named volume I/O speed on your own machine.
4. Permissions: reproduce `EACCES` for a non-root process, fix it three ways, and rank the fixes.
5. Backup and restore: tar a volume, restore it into a new one, and do a logical `pg_dump` backup.

**Starter**: a dependency-light Node notes API that persists to a configurable data directory and
reports, via `/health`, whether that directory is writable.

## Week 04 - Networking

> "It works from inside the container, so why can't the other container reach it?"

**Outcomes**

1. Explain the network namespace, the bridge, and the veth pair, and draw a packet's path from the host to
   a container.
2. Explain why name resolution works on user-defined networks and not on the default bridge.
3. Distinguish published ports (host to container) from container ports (container to container).
4. Reach a service on the host from a container, on Docker Desktop and on Linux.
5. Segment an application into network tiers, including an `--internal` network with no egress.
6. Diagnose connectivity failures from the error alone: `ENOTFOUND`, `ECONNREFUSED`, and timeout each
   point at a different layer.

**Exercises**

1. Default bridge versus user-defined bridge: DNS, the embedded resolver at `127.0.0.11`, aliases and
   DNS round-robin.
2. Ports: published versus container ports, binding to `127.0.0.1`, and why `-p` is irrelevant between
   containers.
3. Container to host: why `localhost` fails, `host.docker.internal`, and the Linux `host-gateway` form.
4. Segmentation: a three-tier topology with an internal network, proven by tests that must fail.
5. Troubleshooting lab: a script creates five broken topologies; diagnose each with `netshoot` and
   write the root cause.

**Starter**: a zero-dependency Node service that can play "frontend" or "backend" and calls a configured
upstream, reporting the exact network error code with a hint.

---

## Week 05 - Docker Compose

> From five `docker run` commands in a text file to one declarative, reviewable stack definition.

**Outcomes**

1. Translate every `docker run` flag from Weeks 03 and 04 into Compose, and back.
2. Explain the Compose project model: project name, default network, service DNS, container naming.
3. Use `depends_on` with `condition: service_healthy`, and explain why bare `depends_on` does not
   mean "ready".
4. Manage configuration with `.env`, `env_file`, interpolation, defaults and required variables, and
   explain precedence.
5. Structure dev versus CI versus prod with `compose.override.yaml`, multiple `-f` files, `profiles` and
   `include`, and know which to reach for.
6. Run a fast development loop with `develop.watch` (sync, rebuild, sync+restart).
7. Run one-off tasks (migrations, seeds) correctly with `docker compose run --rm`.

**Exercises**

1. Translate: convert the Week 03 + 04 manual stack (API, Postgres, network, volume) into a single
   `compose.yaml`, then prove equivalence with `docker compose config` and `docker inspect`.
2. Startup ordering (diagnosis): a stack that fails intermittently because the API starts before
   Postgres accepts connections. Fix with healthchecks and `service_healthy`, plus application-level
   retry, and explain why both are needed.
3. Configuration and environments: one base file, a dev override, a CI file; demonstrate precedence of
   shell env, `.env`, `env_file` and `environment:`. Required-variable errors with `${VAR:?message}`.
4. Dev loop (measurement): `develop.watch` versus a bind mount versus rebuild-on-change, timed from save
   to updated response.
5. Operations: scaling a stateless service, `docker compose logs -f` filtering, `exec`, `run --rm` for a
   migration, `down` versus `down -v` (and why `-v` in a shared script is dangerous).

**Starter**: a three-service app (web API, Postgres, Redis worker queue) that later weeks keep extending.
This becomes the capstone's base.

**Interview focus**: Compose in production (when it is fine, when it is not), Compose versus Kubernetes
manifests, secrets in Compose.

## Week 06 - Advanced Builds: Multi-stage, Base Images, Multi-architecture

> This is where the size problems diagnosed in Week 02 actually get solved.

**Outcomes**

1. Write multi-stage builds for interpreted (Node, Python) and compiled (Go, Java) languages.
2. Use named stages and `--target` for dev, test and prod images from one Dockerfile.
3. Choose a base image: full, `-slim`, Alpine (musl), distroless, `scratch`, and Docker Hardened /
   Chainguard-style images, and argue the trade-offs (size, CVE count, debuggability, libc).
4. Pin base images by digest and keep them fresh with automated bumping (Renovate or Dependabot).
5. Use BuildKit cache mounts (`RUN --mount=type=cache`) and bind mounts in builds.
6. Build multi-platform images with `buildx` (`linux/amd64`, `linux/arm64`), and explain QEMU emulation
   versus native builders versus cross-compilation.

**Exercises**

1. Shrink it (measurement): take Week 02's fixed Dockerfile to a multi-stage build; record size,
   layer count, and CVE count (Docker Scout or Trivy) before and after.
2. Go to `scratch`: compile a static Go binary into a `scratch` image, then debug the three things that
   break (CA certificates, timezone data, non-root user).
3. One Dockerfile, three targets: `dev` (with tooling and watch), `test` (runs the suite), `prod`
   (minimal). Prove `prod` contains no test dependencies.
4. Cache mounts (measurement): dependency install time with and without `--mount=type=cache` after a
   lockfile change.
5. Multi-arch: build and push an `amd64` + `arm64` image to a local registry, inspect the manifest list,
   and time emulated versus cross-compiled builds.

**Closes the TODOs** left in Week 01 exercise 3 and Week 02 exercise 5 (single stage, floating base tag,
build tooling in the runtime image, multi-platform).

## Week 07 - Production Readiness and Security

> The image works. Now make it safe to run, safe to operate, and honest about its health.

**Outcomes**

1. Run as non-root, drop capabilities (`--cap-drop ALL`), use `no-new-privileges`, a read-only root
   filesystem with tmpfs for writable paths, and explain what each control prevents.
2. Explain why the Docker socket is root-equivalent and what rootless Docker changes.
3. Set memory, CPU and PID limits, and explain OOM-kill behaviour and exit code 137.
4. Write a correct `HEALTHCHECK`, and distinguish liveness from readiness.
5. Configure restart policies and explain their interaction with crash loops.
6. Deliver runtime secrets correctly (secret files, Compose `secrets:`), and explain why environment
   variables leak.
7. Operate with logs (drivers, rotation, structured logs), metrics (`docker stats`, cAdvisor), and
   graceful shutdown under load.
8. Scan images (Docker Scout, Trivy), generate an SBOM, and triage findings instead of chasing zero.

**Exercises**

1. Harden it: apply non-root, read-only rootfs, dropped capabilities and `no-new-privileges` to the Week
   05 stack, and prove each with a test that a malicious command now fails.
2. Limits (measurement and diagnosis): trigger an OOM kill on purpose, read the evidence
   (`OOMKilled: true`, exit 137), and size the limit from measured usage.
3. Health: a service that is "running" but not serving; add a healthcheck that detects it, and wire it
   into Compose `depends_on` and restart behaviour.
4. Secrets: move the Postgres password from `environment:` to Compose secrets; prove it no longer appears
   in `docker inspect`.
5. Scan and triage: scan the Week 06 images, produce an SBOM, and write a triage note classifying every
   critical and high finding as fix, accept with reason, or not reachable.

**Closes the TODOs** from Weeks 01 and 02: root user, missing `HEALTHCHECK`, resource limits,
log rotation, secrets handling.

## Week 08 - CI/CD and Capstone

> Everything from the previous seven weeks, automated, verified and shipped.

**Outcomes**

1. Build, test, scan and push images in GitHub Actions with `docker/build-push-action`.
2. Make CI builds fast with registry or `type=gha` cache backends, and measure the effect.
3. Tag images by commit SHA and semantic version from git metadata, and deploy by digest.
4. Generate provenance and SBOM attestations, sign images with cosign (keyless), and verify signatures.
5. Gate a pipeline on scan results with a documented exception process.
6. Deploy the stack to a single host with Compose and do a zero-surprise rollback.

**Exercises**

1. Pipeline: lint (hadolint) -> build -> test against the built image -> scan -> push to GHCR.
2. CI cache (measurement): cold versus warm pipeline build time with and without a cache backend.
3. Supply chain: attach SBOM and provenance, sign with cosign, verify, and show a tampered image failing
   verification.
4. Release flow: tag-driven releases, immutable version tags, deploy by digest, and roll back to the
   previous digest.

**Capstone**: take the Week 05 application through every week's standard: multi-stage, multi-arch,
non-root, read-only, health-checked, resource-limited, secrets via files, network-segmented, persisted
with backups, built and signed in CI, and deployed by digest. Graded against a published rubric with one
row per week.

---

## Cross-cutting threads

| Thread | Introduced | Deepened | Enforced |
| --- | --- | --- | --- |
| Secrets never in images | 02 (`ARG`/`ENV` leak) | 05 (Compose env) | 07 (runtime secrets), 08 (scanning gate) |
| Non-root | 03 (permissions on mounts) | 06 (`scratch` user) | 07 (hardening) |
| Graceful shutdown | 02 (exec form, signals) | 05 (`stop_grace_period`) | 07 (under load) |
| Reproducibility | 02 (`npm ci`, tags) | 06 (digest pinning) | 08 (provenance) |
| Data safety | 03 (volumes, backups) | 05 (`down -v` hazard) | 08 (capstone backup drill) |
| Network exposure | 01 (`-p`) | 04 (bind address, segmentation) | 07 (least exposure) |
| Measurement | 02 (build cache) | 03, 05, 06 | 08 (CI timings) |

## Runtime baseline

Weeks 01 and 02 use `node:20-alpine`. Node 20 reached end of life in April 2026, so from Week 03 onward
the starters use `node:24-alpine` (the current active LTS). This is also a deliberate teaching point: a
base image tag that was correct when written becomes a liability later, which is exactly the
"pin, then bump automatically" problem Week 06 solves.
