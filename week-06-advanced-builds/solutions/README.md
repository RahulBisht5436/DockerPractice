# Week 06 Solutions

Each folder holds a `commands.sh` that reproduces the exercise end to end, an `explanation.md` with the
reasoning, the real output and the usual mistakes, and the solution Dockerfiles.

**All output in these solutions is real**, captured on Docker Desktop with the WSL 2 backend and the
containerd image store (Docker Engine 29.4.3, buildx v0.33, BuildKit v0.29, Windows 11, 20 CPUs) on
2026-12-08. Vulnerability counts come from Trivy 0.77.0 and will be different on the day you run them.
Timings depend on your network and CPU; compare ratios, not absolute numbers.

## Contents

| Folder | Exercise | Solution files |
| --- | --- | --- |
| [exercise-01/](exercise-01/) | Shrink the Week 02 image: size, layers, findings | `Dockerfile.alpine`, `Dockerfile.alpine-no-npm`, `Dockerfile.distroless`, `Dockerfile.minimal` |
| [exercise-02/](exercise-02/) | A Go binary on `scratch`: four failures, four fixes | `Dockerfile` |
| [exercise-03/](exercise-03/) | One Dockerfile, `dev`, `test` and `prod` targets | `Dockerfile` |
| [exercise-04/](exercise-04/) | Cache mounts, measured | `Dockerfile.cache`, `Dockerfile.cache-revalidate` |
| [exercise-05/](exercise-05/) | Multi-arch: registry, manifest list, emulation versus cross-compilation | `Dockerfile.cross` |

## Headline results, if you only read one thing

| Measurement | Result |
| --- | --- |
| Week 02 image (`node:20.18-alpine`) versus `node:24-alpine` (ex. 1) | 48.6 MB versus 64.4 MB; 157 findings (4 critical) versus 26 (0 critical) |
| Multi-stage alone, same base (ex. 1) | 64.4 MB to 63.8 MB: nothing to leave behind for this app |
| Where the remaining 26 findings were (ex. 1) | All in npm's bundled dependencies; the app's own packages had none |
| Deleting npm from the runtime stage (ex. 1) | 0 findings, same size |
| Distroless, all versus fixable findings (ex. 1) | 101 versus 36: Debian lists unfixed issues, Alpine does not |
| Go builder image versus final `scratch` image (ex. 2) | 316.64 MB versus 3.35 MB |
| `-trimpath -ldflags "-s -w"` (ex. 2) | 6.29 MB to 3.35 MB |
| `prod` target contents (ex. 3) | 82 packages, no `supertest`, no tests; test stage never ran |
| Cache mount after a lockfile change, 83 / 259 packages (ex. 4) | No saving / about 1 s of 8.4 s |
| `--no-cache` and `--no-cache-filter` (ex. 4) | Both empty the cache mount |
| arm64 build, emulated versus cross-compiled (ex. 5) | 103 s versus 7.4 s |

## Running the scripts

The scripts are bash. On Windows, run them from Git Bash or WSL. They need internet access (base images,
the npm registry, and `https://example.com/` for exercise 2). Exercise 1 takes about four minutes (the
first Trivy run downloads its database into the `w6-trivy-cache` volume), exercise 4 about five, and
exercise 5 about seven, most of it the emulated arm64 builds.

Each script removes the containers, registry and builder it created. Images are kept, so you can inspect
them; remove them with `docker image rm $(docker image ls -q 'week06-*')`.
