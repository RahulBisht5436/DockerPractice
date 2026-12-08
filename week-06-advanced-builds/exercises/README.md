# Week 06 Exercises

Five exercises. Two are measurement exercises (1 and 4), one is a diagnosis exercise (2), and all five
end with acceptance criteria you can check with a command.

## Conventions

- Run every command from this `exercises/` folder unless the exercise says otherwise. The build context
  is the app folder (`node-app` or `go-app`); the Dockerfile is passed with `-f`.
- Image names start with `week06-`, so `docker image ls 'week06-*'` shows everything you built.
- Published ports are bound to `127.0.0.1`: 18610 (exercise 1), 18620 (exercise 2), 18650 and the
  registry on 5000 (exercise 5).
- **Sizes**: report the compressed size, `docker image inspect -f '{{.Size}}' IMAGE`. That is what a
  registry stores and a pull downloads. On Docker Desktop's containerd image store, `docker image ls`
  shows disk usage instead (compressed blobs plus the unpacked filesystem), roughly twice as large.
  Concepts section 2 explains the difference.
- **Scanning**: Docker Scout needs a Docker Hub login. Trivy works without one and runs as a container.
  Scan a saved tarball so that the scanner never gets the Docker socket:

  ```bash
  docker save -o img.tar week06-node:before
  docker run --rm -v w6-trivy-cache:/root/.cache -v "$PWD:/scan" aquasec/trivy:0.77.0 \
    image --input /scan/img.tar --scanners vuln --severity HIGH,CRITICAL
  ```

- The solution scripts are bash. On Windows, run them from Git Bash or WSL.

---

## Exercise 1 - Shrink it (measurement)

**Goal**: take Week 02's fixed Dockerfile (`node-app/Dockerfile`) to a multi-stage build, and find out
which changes actually reduce size, layers and vulnerability findings, and which only look like they do.

### Tasks

1. Build the starter as `week06-node:before`. Record its compressed size, layer count
   (`docker image inspect -f '{{len .RootFS.Layers}}'`), the user it runs as, and its Trivy findings by
   severity.
2. Change only the base image to `node:24-alpine` and rebuild as `week06-node:bump`. Record the same
   numbers. Before you look: do you expect findings to go up or down? Size?
3. Write a multi-stage Dockerfile: a `deps` stage that runs `npm ci --omit=dev`, and a runtime stage
   that copies only `node_modules`, `package.json` and `server.js`, runs as `node`, and pins the base
   image **by digest**. Build it as `week06-node:alpine`.
4. Find out where the remaining findings are. Use Trivy's JSON or template output and look at each
   finding's `PkgPath`. Are they in your application's dependencies?
5. Write a distroless variant (`gcr.io/distroless/nodejs24-debian12:nonroot`). The build stage must use
   the same libc as the runtime: which Node image does that rule out?
6. Fill in this table, then write two sentences: what multi-stage changed for this app, and what it did
   not.

| Variant | Size | Layers | Shell | npm | User | Critical | High | Fixable (`--ignore-unfixed`) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| before | | | | | | | | |
| bump | | | | | | | | |
| alpine (multi-stage) | | | | | | | | |
| distroless | | | | | | | | |

### Acceptance criteria

- [ ] Every variant serves `GET /health` (`docker run -d -p 127.0.0.1:18610:3000 IMAGE`).
- [ ] Your multi-stage image runs as a non-root user and its `FROM` lines are pinned by digest.
- [ ] You can name the directory where the `bump` image's findings live.
- [ ] You can explain why the distroless image has **more** findings than the Alpine one, and why that does
      not make it less secure.
- [ ] You can name one class of vulnerability that none of these scans can see.

---

## Exercise 2 - Go to scratch (diagnosis)

**Goal**: put a Go binary in a `scratch` image, and fix each thing that breaks with a precise
root-cause sentence for each.

The starter, `02-scratch/Dockerfile`, builds a perfectly normal Go binary and copies it into `scratch`.
It builds without errors.

### Tasks

1. Build and run it:

   ```bash
   docker build -t week06-hello:broken -f 02-scratch/Dockerfile go-app
   docker run --rm -p 127.0.0.1:18620:8080 week06-hello:broken
   ```

   The file `/hello` exists, yet the error says `no such file or directory`. Prove why using the build
   stage (`docker build --target build ...` and `ldd /out/hello`).
2. Fix it, run it, and call `/`, `/time` and `/fetch`. Two of them fail. Write the root cause of each.
3. Fix both. There are two ways to fix the time zone failure; implement one and measure the size of both.
4. `GET /` reports `uid: 0`. Make it run as a non-root user. Why must the user be numeric here?
5. Add a `HEALTHCHECK`. The image has no shell, no `curl` and no `wget`: how do you check health? (Read
   `go-app/README.md`.)
6. Strip the binary (`-trimpath -ldflags "-s -w"`) and compare the size with the builder image
   (`golang:1.27`).
7. Rebuild the same binary on `gcr.io/distroless/static-debian12:nonroot` instead of `scratch`. What does
   that image already include that you added by hand?

### Acceptance criteria

- [ ] `/`, `/time` and `/fetch` all return 200; `/` reports a non-zero UID.
- [ ] `docker inspect -f '{{.State.Health.Status}}'` reports `healthy`.
- [ ] `docker exec CONTAINER sh` fails, because there is no shell.
- [ ] You have four root-cause sentences, one per failure.
- [ ] Your final image is under 5 MB compressed.

---

## Exercise 3 - One Dockerfile, three targets

**Goal**: `dev`, `test` and `prod` images from one Dockerfile, with proof that test tooling never reaches
`prod` and that a failing test fails the build.

### Tasks

1. Complete `03-targets/Dockerfile`. Its stages are named; each has a TODO.
2. Build all three targets (commands at the top of the file).
3. Build with **no** `--target` and show from the build log (`--progress=plain`) which stages ran.
   Does the `test` stage run?
4. Prove `prod` has no `supertest` and no test files, and that `dev` has both.
5. Add a failing test to a **copy** of `node-app` and build the `test` target from the copy. What exit
   code does the build return? Is an image produced?
6. From the same broken copy, build the default target. What does this mean for a CI pipeline that only
   runs `docker build .`?
7. Rebuild the `test` target with nothing changed. Did the tests run? How do you force them to run?

### Acceptance criteria

- [ ] `docker run --rm --entrypoint node week06-node:prod -e "require('supertest')"` fails with
      `Cannot find module`.
- [ ] `week06-node:dev` runs `node --watch` and has `supertest`.
- [ ] A failing test makes `docker build --target test` exit non-zero.
- [ ] You can explain why `docker build .` alone is not a test gate, and name two fixes.

---

## Exercise 4 - Cache mounts (measurement)

**Goal**: measure what `RUN --mount=type=cache` saves after a dependency change, and find the conditions
under which it saves nothing.

`04-cache/` contains a baseline `Dockerfile.nocache`, a second lockfile in `variant-b/` (one extra
dependency), a heavier dependency set in `heavy/a` and `heavy/b` (259 production packages), and
`measure-install.sh`, which times builds after a lockfile change.

### Tasks

1. Measure the baseline, for both dependency sets:

   ```bash
   cd 04-cache
   ./measure-install.sh Dockerfile.nocache 6
   SET=heavy ./measure-install.sh Dockerfile.nocache 6
   ```

2. Write `Dockerfile.cache` with a cache mount for npm's cache directory (`npm config get cache` in the
   image tells you where it is). Should you keep `npm cache clean --force`? Measure both sets again.
3. Try `--prefer-offline`. Does it make a difference here?
4. Prove the cache mount is real: build an install step with `RUN --network=none` and `npm ci --offline`,
   with and without the cache mount.
5. Prove the cache is not in the image.
6. Write a cache-mount demonstration: one build writes a file into a cache mount, the next reads it. Now
   build the reading step with `--no-cache`, then once more without. What happened to the cache?
7. Write one paragraph: when would you expect cache mounts to matter far more than they did here, and when
   do they not help at all?

### Acceptance criteria

- [ ] You have median build times for four cases: small and heavy, each with and without the mount.
- [ ] The offline install succeeds only with the cache mount.
- [ ] The image size is identical with and without the cache mount.
- [ ] You can say what `--no-cache` does to cache mounts on your builder, from your own output.

---

## Exercise 5 - Multi-arch

**Goal**: build one image for `linux/amd64` and `linux/arm64`, push it to a local registry, inspect the
manifest list, and measure emulation against cross-compilation.

### Setup

```bash
docker run -d --name w6-registry -p 127.0.0.1:5000:5000 registry:3
docker buildx create --name w6-multiarch --driver docker-container --driver-opt network=host --bootstrap
docker buildx inspect w6-multiarch          # which platforms can it build?
```

### Tasks

1. Build and push the starter, `05-multiarch/Dockerfile.emulated`, for both platforms (command at the
   top of the file). Time it.
2. Inspect the result: `docker buildx imagetools inspect localhost:5000/week06-hello:emulated`. What is
   the top-level media type, and how many manifests does it list? What are the ones with platform
   `unknown/unknown`?
3. Run each platform: `docker run --rm --platform linux/arm64 -p 127.0.0.1:18650:8080 ...` and check
   `arch` in `GET /`. How can an arm64 binary run on your amd64 machine?
4. Write `Dockerfile.cross` that compiles on the builder's platform for the target platform, using
   `--platform=$BUILDPLATFORM` and the `TARGETOS` / `TARGETARCH` build arguments.
5. Time both Dockerfiles for each platform with the build cache disabled (`--no-cache`), after a warm-up
   build so that base images are already pulled:

   ```bash
   docker buildx build --builder w6-multiarch --no-cache --platform linux/arm64 \
     -o type=cacheonly -f 05-multiarch/Dockerfile.emulated go-app
   ```

6. Which part of a Node.js multi-arch build could you **not** cross-compile this way, and why?

### Acceptance criteria

- [ ] `imagetools inspect` lists `linux/amd64` and `linux/arm64` manifests under one tag.
- [ ] Each platform's container reports the matching `arch`.
- [ ] You have timings for four combinations and can explain the largest difference.

### Cleanup

```bash
docker rm -f w6-registry
docker buildx rm w6-multiarch
docker image rm $(docker image ls -q 'week06-*') 2>/dev/null
```
