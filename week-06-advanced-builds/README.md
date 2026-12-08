# Week 06 - Advanced Builds: Multi-stage, Base Images, Multi-architecture

> "Why is the image 1 GB, why does the scanner report 150 vulnerabilities, and why does it not run on the
> new arm64 servers?" This is where the size and supply-chain problems diagnosed in Week 02 get solved,
> measured, and honestly qualified.

## Who this week is for

Anyone who can write a correct single-stage Dockerfile (Week 02) and run a multi-service stack (Week 05),
and who now needs images that are small, patched, reproducible, and built for more than one CPU
architecture.

## Learning outcomes

By the end of this week you should be able to:

1. Write multi-stage builds, and predict how much they will save for a compiled versus an interpreted
   application.
2. Build `dev`, `test` and `prod` images from one Dockerfile, and prove that test tooling never reaches
   production.
3. Put a static binary on `scratch`, and fix the four things that break: dynamic linking, CA certificates,
   time zone data, and the root user.
4. Choose between full, `-slim`, Alpine, distroless, `scratch` and hardened base images, and argue the
   trade-offs: size, findings, libc, debuggability and who patches it.
5. Read a vulnerability scan critically: where findings live, fixable versus unfixed, and what the
   scanner cannot see.
6. Pin base images by digest and keep them current automatically.
7. Use BuildKit cache mounts, and measure when they help and when they do not.
8. Build multi-platform images, inspect a manifest list, and explain emulation versus cross-compilation.

## Time budget

Roughly 8 to 10 hours.

- Reading `01-concepts.md`: 2 hours
- Videos from `02-resources.md`: 1 hour
- Exercises 1 to 5: 4.5 to 5.5 hours (exercise 5 includes slow emulated builds)
- Solutions and interview questions: 1.5 hours

## Prerequisites

- Weeks 01 to 05 completed, especially Week 02's layers and cache.
- About 3 GB of free disk: `golang:1.27` for two platforms, Node, distroless and Trivy images, and its
  vulnerability database.
- Internet access throughout (base images, the npm registry, and HTTPS calls in exercise 2).
- `docker buildx version` works. Docker Desktop includes buildx and QEMU emulation; on Linux, install
  emulation with `docker run --privileged --rm tonistiigi/binfmt --install all` for exercise 5.
- **Windows users**: the solution scripts are bash; run them from Git Bash or WSL.

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | Multi-stage, targets, base images, scratch, scanning, pinning, cache mounts, multi-platform |
| [02-resources.md](02-resources.md) | Videos and the official build documentation |
| [03-cheatsheet.md](03-cheatsheet.md) | Every build command and Dockerfile pattern used this week |
| [interview-questions.md](interview-questions.md) | Level 1, 2 and 3 questions on image builds |
| [exercises/](exercises/) | Two apps and five exercises |
| [solutions/](solutions/) | Worked solutions with real measured output |

## Suggested order

1. Read `01-concepts.md` sections 1 to 3 (multi-stage, targets, how BuildKit chooses stages).
2. Do exercise 3, then exercise 2.
3. Read sections 4 to 8 (sizes, base images, scratch, scanning, pinning), then do exercise 1.
4. Read section 9 (cache mounts), then do exercise 4.
5. Read sections 10 and 11 (multi-platform), then do exercise 5.
6. Read section 12 and work through the interview questions.

## Completion checklist

- [ ] I can explain why multi-stage saved 99 % for the Go service and almost nothing for the Node API.
- [ ] I fixed all four `scratch` failures and can state the root cause of each in one sentence.
- [ ] I proved `prod` contains no test dependencies with a command that must fail.
- [ ] I know why `docker build .` is not a test gate, and how to make one.
- [ ] I found where an image's vulnerability findings actually live.
- [ ] I can explain why a distroless image can show more findings than an Alpine one.
- [ ] I can name something no image scanner in this week could see.
- [ ] My production Dockerfiles pin base images by digest.
- [ ] I measured a cache mount, proved it was used, and know what `--no-cache` does to it.
- [ ] I pushed a two-platform image to a registry and read its manifest list.
- [ ] I can explain why the emulated arm64 build was 14 times slower.

## Common traps this week

- Expecting multi-stage to shrink an interpreted app that has no build step.
- Building `prod` from a stage that installed devDependencies, then "pruning".
- `CMD npm test` instead of `RUN npm test`, so failing tests do not fail the build.
- cgo left enabled, so a `scratch` image fails with `no such file or directory`.
- `InsecureSkipVerify` instead of shipping a CA bundle.
- Comparing raw vulnerability counts across distributions.
- Treating a clean scan as proof that nothing is vulnerable.
- Pinning a version tag and never updating it.
- Measuring cache mounts with `--no-cache`, which empties them.
- Building other platforms under emulation when the toolchain could cross-compile.
- Mounting the Docker socket into a scanner or build tool.

---

Previous: [Week 05 - Docker Compose](../week-05-docker-compose/README.md) |
Next: Week 07 - Production Readiness and Security (planned, see
[COURSE-PLAN.md](../COURSE-PLAN.md#week-07---production-readiness-and-security))
