# Week 08 Solutions

Each folder holds a `commands.sh` that reproduces the exercise end to end, an `explanation.md` with
the reasoning, the real output and the usual mistakes, and whatever files the exercise asked for.

**All output in these solutions is real**, captured on Docker Desktop with the WSL 2 backend and the
containerd image store (Docker Engine 29.1.3, Compose v5.0.2, buildx v0.30.1, kernel
6.6.87.2-microsoft-standard-WSL2, Windows 11, 12 CPUs, 15.5 GiB available to the VM) on 2026-12-17.
Trivy is 0.77.0, hadolint v2.14.0, cosign v2.6.1. Vulnerability counts move with the database and
timings move with your machine; compare ratios and shapes, not absolute values.

## Contents

| Folder | Exercise | Solution files |
| --- | --- | --- |
| [exercise-01/](exercise-01/) | The four gates, each proved by making it fail | `build-test-scan-push.yml`, `Dockerfile.root` |
| [exercise-02/](exercise-02/) | CI cache: cold against warm, and what `--cache-to` costs | - |
| [exercise-03/](exercise-03/) | Attestations, signing, and a tampered tag | `Dockerfile.tampered` |
| [exercise-04/](exercise-04/) | Release by digest, roll back, and the migration that will not | - |
| [capstone/](capstone/) | Eight weeks in one stack, with a checker that has been broken on purpose | `compose.prod.yaml`, `verify.sh` |

## Headline results, if you only read one thing

| Measurement | Result |
| --- | --- |
| What hadolint found in a deliberately bad Dockerfile (ex. 1) | 9 findings, exit 1 - and **none** of them were the missing `USER`, the token in `ENV`, or `COPY . .` |
| Why DL3002 missed the missing `USER` (ex. 1) | It matches an explicit `USER root`; the absence of a line is textually unremarkable |
| The smoke test against an image with `USER node` removed (ex. 1) | 8 passed, 1 failed. Every functional check stayed green - hardening regressions are invisible to feature tests |
| `/proc/1/comm` for a Node process (ex. 1) | `MainThread`. An assertion against it passes for a shell-wrapped entrypoint too |
| `--ignore-unfixed` on 64 findings (ex. 1) | Changed nothing. Not one was unfixable |
| Pushing the same unchanged build twice (ex. 1) | Index digest **different**, image manifest digest **identical**. Provenance embeds build time |
| Cold build against warm with a registry cache (ex. 2) | 18.4 s to 7.3 s - 2.5x, median of three runs each |
| A registry cache against a laptop with nothing pruned (ex. 2) | 7.3 s against 3.1 s. CI cannot match a warm local cache, by construction |
| Editing `src/api.js` against editing `package.json` (ex. 2) | 9.8 s against 12.5 s - the whole argument for copying the lockfile first, in one number |
| `COPY --from=deps node_modules` after `npm ci` re-ran (ex. 2) | Still `CACHED`. It is keyed on the copied content, not on whether its stage ran |
| `mode=max` against `mode=min` for the cache export (ex. 2) | 1.2 s slower, 1.5 MB larger, **the same 8 cached steps**. On this build it buys nothing |
| What `--cache-to` costs a build that was happening anyway (ex. 2) | +1.0 s, about 13%, on every build including throwaway ones |
| A build without `--sbom`/`--provenance` (ex. 3) | A single manifest and no index - there is nowhere for an attestation to live |
| The base image, read out of the provenance (ex. 3) | `pkg:docker/node@24-alpine deb5d667…` - the one component no SBOM of a `node:` image contains |
| What `cosign sign` added to the registry (ex. 3) | A `sha256-<digest>.sig` tag. The image is untouched, as it must be |
| `cosign verify` by tag after someone re-pointed the tag (ex. 3) | Exit 10, **"no signatures found"** - not "invalid". Gate on exit 0, nothing else |
| `cosign verify` by the original digest after the swap (ex. 3) | Exit 0, and it still serves the original image |
| A rollback, measured under load (ex. 4) | 10.5 s, 5 of 499 requests failed. Not instant, not free |
| The rollback's effect on the database (ex. 4) | None. 1.0.0 code, 1.1.0 schema, Postgres `42703` |
| What the health checks said about that (ex. 4) | `/health` 200, `/ready` 200, `/` 200, `/jobs` **500**. The deploy reported success |
| `docker compose up -d` after someone re-pointed the `1.0.0` tag (ex. 4) | Ran the 1.1.0 image. The digest-pinned deployment did not |
| The capstone rubric (capstone) | **8 / 8**, with each row proved by breaking it |
| How many of the eight checks were wrong on the first attempt (capstone) | **Three.** All failing closed, and the break test is what found them |

## Running the scripts

The scripts are bash. On Windows, run them from Git Bash or WSL. Run each from its own directory,
because they resolve the application and the stack with paths relative to themselves:

```bash
cd week-08-cicd-and-capstone/solutions/exercise-01
bash commands.sh
```

Rough timings: exercise 1 about 4 minutes (the smoke test alone is 41 s and runs twice), exercise 2
about 12 minutes and the most destructive - it runs `docker buildx prune -af` repeatedly, which
empties the build cache for everything else on your machine - exercise 3 about 3 minutes, exercise 4
about 2.5 minutes, the capstone about 8 minutes.

Each script removes the containers, volumes, registry and builder it created.

## Two things that will bite you

**The credential helper.** Every script here points `DOCKER_CONFIG` at a directory whose
`config.json` is `{}`:

```bash
mkdir -p "$WORK/dockercfg" && printf '{}' > "$WORK/dockercfg/config.json"
export DOCKER_CONFIG="$WORK/dockercfg"
```

Without it, buildx fails with `error getting credentials - err: exit status 1` on builds that touch
nothing but a local registry needing no authentication at all. It is the Docker Desktop credential
helper, not your registry - a point worth remembering, because the error says the opposite.

**cosign in a container runs as uid 65532.** `generate-key-pair` writes to the working directory and
fails with `permission denied` unless the mounted directory is writable by that uid. A throwaway
directory with `chmod 777` is the quick answer. Against a plain-HTTP local registry every cosign
call also needs `--allow-insecure-registry --allow-http-registry` and `--network host`.

## Nothing here runs in CI

`exercise-01/build-test-scan-push.yml` is a reference workflow, kept in the solutions folder rather
than `.github/workflows/` so it does not fire on this teaching repository. Copy it into a real
project to use it. Everything else in this week runs against `registry:3` on `127.0.0.1:5000`, which
is the point: a pipeline you can only test by pushing to `main` and waiting four minutes is a
pipeline you will not understand.
