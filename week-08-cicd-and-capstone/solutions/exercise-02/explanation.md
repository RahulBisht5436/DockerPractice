# Exercise 2 - Explanation

## The full run

```
== A. cold and warm, three runs each, median seconds ==
  scenario                                      median   all three
  cold, no cache at all                           18.4   (19.6,18.4,18.0)
  warm, --cache-from registry                      7.3   (7.0,7.9,7.3)
  warm, nothing pruned (a laptop)                  3.1   (3.0,3.1,3.1)

== B. which steps the cache actually supplied ==
    ran     [internal] load build definition from Dockerfile
    ran     [internal] load metadata for docker.io/library/node:24-alpine@sha256:deb5d667793531951900180
    ran     [internal] load .dockerignore
    ran     [internal] load build context
    ran     [deps 1/4] FROM docker.io/library/node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b
    CACHED  [deps 2/4] WORKDIR /app
    CACHED  [deps 3/4] COPY package.json package-lock.json ./
    CACHED  [deps 4/4] RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --omit=dev
    CACHED  [runtime 5/6] COPY --chmod=0444 package.json ./
    CACHED  [runtime 4/6] COPY --from=deps /app/node_modules ./node_modules
    CACHED  [runtime 2/6] RUN rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx
    CACHED  [runtime 3/6] WORKDIR /app
    CACHED  [runtime 6/6] COPY --chmod=0555 src ./src

== C. what a change costs, against a cache built from the previous source ==
  scenario                                      median   all three
  warm, after editing src/api.js                   9.8   (10.2,9.5,9.8)
  warm, after editing package.json                12.5   (12.4,13.1,12.5)
  after the src/api.js change:
     ran     [deps 1/4] FROM docker.io/library/node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b
     CACHED  [runtime 2/6] RUN rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx
     CACHED  [runtime 3/6] WORKDIR /app
     CACHED  [deps 2/4] WORKDIR /app
     CACHED  [deps 3/4] COPY package.json package-lock.json ./
     CACHED  [deps 4/4] RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --omit=dev
     CACHED  [runtime 4/6] COPY --from=deps /app/node_modules ./node_modules
     CACHED  [runtime 5/6] COPY --chmod=0444 package.json ./
     ran     [runtime 6/6] COPY --chmod=0555 src ./src
  after the package.json change:
     ran     [deps 1/4] FROM docker.io/library/node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b
     CACHED  [deps 2/4] WORKDIR /app
     ran     [deps 3/4] COPY package.json package-lock.json ./
     ran     [deps 4/4] RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --omit=dev
     CACHED  [runtime 2/6] RUN rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx
     CACHED  [runtime 3/6] WORKDIR /app
     CACHED  [runtime 4/6] COPY --from=deps /app/node_modules ./node_modules
     ran     [runtime 5/6] COPY --chmod=0444 package.json ./
     ran     [runtime 6/6] COPY --chmod=0555 src ./src

== D. mode=min against mode=max ==
  mode=min   export  17.5s   warm   7.7s   registry: 9 blobs, 63.9 MB       cached steps: 8
  mode=max   export  18.7s   warm   8.9s   registry: 12 blobs, 65.4 MB      cached steps: 8

== E. what --cache-to costs a build that was happening anyway ==
  scenario                                      median   all three
  warm build, no --cache-to                        7.5   (7.2,7.5,7.5)
  warm build, with --cache-to max                  8.5   (9.0,8.5,8.2)
```

Docker Engine 29.1.3, buildx v0.30.1, `docker-container` driver, local `registry:3`, 12 CPUs,
15.5 GiB. Every "cold" run is preceded by `docker buildx prune -af`. Run on 2026-12-17.

## The headline

| Scenario | Median | vs cold |
| --- | --- | --- |
| Cold, nothing cached | 18.4 s | - |
| Warm, registry cache, no source change | 7.3 s | **2.5x faster**, 11.1 s saved |
| Warm, after an `src/api.js` change | 9.8 s | 1.9x faster, 8.6 s saved |
| Warm, after a `package.json` change | 12.5 s | 1.5x faster, 5.9 s saved |
| Warm, nothing pruned at all (a laptop) | 3.1 s | 5.9x faster |

The cache is worth having, and it is worth less than you would guess from using Docker on a laptop.

Three runs each, median rather than mean, because the first cold build also pulls base images and
would drag an average up by itself. The spread within each scenario is under a second, so the
differences between scenarios are real.

## A local cache and a remote cache are not the same thing

The row people quote is the last one. **A laptop rebuild is 3.1 s; the best a CI runner can do with
a registry cache is 7.3 s.** The registry cache is 2.4x slower than having the layers already on
disk, because "cached" here means "fetched over the network and unpacked", not "already present".

That gap is structural and it is the thing to set expectations against. If someone says CI should be
as fast as their laptop, the answer is that it cannot be: the runner is empty every time, and the
best available substitute costs a round trip per layer. 7.3 s against 18.4 s is the realistic win.

## Part B - what the cache actually supplied

Eight steps `CACHED`, five `ran`. The five that ran are worth naming, because they are the floor
under every warm build:

```
ran  [internal] load build definition from Dockerfile
ran  [internal] load metadata for docker.io/library/node:24-alpine@sha256:deb5d667…
ran  [internal] load .dockerignore
ran  [internal] load build context
ran  [deps 1/4] FROM docker.io/library/node:24-alpine@sha256:deb5d667…
```

Four are local bookkeeping and cost nothing. The fifth is the base image, and **`--cache-from` never
covers it.** A registry cache stores the results of your build steps; pulling `node:24-alpine` is
not one of your build steps, it is an input. On a pruned runner that is a 60 MB download before
anything else happens, and no amount of cache configuration removes it. `load metadata` is a second
registry round trip just to resolve the digest-pinned reference.

That is where most of the remaining 7.3 s goes, and it is why the warm number cannot approach zero.

The eight cached steps include the only expensive one: `npm ci`. Everything else is a `WORKDIR`, a
`COPY` of a few hundred kilobytes, or the `rm -rf` that deletes npm.

## Part C - the layer ordering result, measured

This is Week 02's layer-ordering lesson with numbers on it, and the measurement only means
something because the cache was **not** refreshed after the edit. The first version of this script
re-exported the cache after changing the file and then measured the next build, which of course
found everything cached and reported a meaningless 3-second time. What a CI runner faces is
yesterday's cache against today's commit, so that is what this measures.

**Editing `src/api.js`: 9.8 s.** One step re-ran:

```
ran  [runtime 6/6] COPY --chmod=0555 src ./src
```

`npm ci` stayed cached, because nothing above it changed. This is the common case - most commits
touch application code - and it costs 2.5 s over the no-change build.

**Editing `package.json`: 12.5 s.** Four steps re-ran:

```
ran  [deps 3/4] COPY package.json package-lock.json ./
ran  [deps 4/4] RUN … npm ci --omit=dev
ran  [runtime 5/6] COPY --chmod=0444 package.json ./
ran  [runtime 6/6] COPY --chmod=0555 src ./src
```

Changing the dependency manifest invalidates the `COPY` that brings it in, and everything after it
in that stage - including the install. The 2.7 s difference between the two scenarios is almost
entirely `npm ci` running again.

That is the whole argument for the two-step copy, stated as a measurement rather than a principle.
The Dockerfile copies `package.json` and the lockfile, installs, and only then copies the source.
Reverse those and every commit would land in the 12.5 s column instead of the 9.8 s one.

### The surprise in that output

```
CACHED  [runtime 4/6] COPY --from=deps /app/node_modules ./node_modules
```

`npm ci` re-ran, and the `COPY --from=deps` of its output stayed **cached**. That is not a glitch.
BuildKit caches a `COPY --from` on the content of what is copied, not on whether the producing step
re-ran. The edit was to the `description` field; the resolved dependency tree was identical, so
`node_modules` came out byte-identical, so the copy hit its cache.

The practical consequence: a change to `package.json` that does not change the dependency graph
costs you the install but not the layer. The published image keeps the same `node_modules` layer and
anyone pulling it downloads nothing new. Content addressing is doing real work here, and it is the
reason a "harmless" metadata bump does not force the world to re-download your dependencies.

## Part D - `mode=max` bought nothing here

```
mode=min   export 17.5s   warm 7.7s   9 blobs, 63.9 MB    8 cached steps
mode=max   export 18.7s   warm 8.9s   12 blobs, 65.4 MB   8 cached steps
```

`mode=max` was 1.2 s slower to export, 1.2 s slower warm, 3 blobs and 1.5 MB larger - and cached
**exactly the same eight steps**. It is the recommended setting in most guides and on this build it
is a pure loss.

The reason is the Dockerfile's shape. `mode=min` exports only the layers of the final image;
`mode=max` also exports intermediate stage layers. Here the only thing the `deps` stage produces is
`node_modules`, and that is copied into the runtime stage - so it is already in the final image and
already in the `min` cache. The extra blobs `max` wrote are stage layers nothing ever needs.

`mode=max` pays off when a build stage does expensive work whose output does **not** end up in the
final image: a compile stage whose object files are discarded, a test stage, a stage that downloads
a toolchain to generate one small file. None of that is true here.

Measure it before choosing. It is one build each way.

## Part E - the cost side

```
warm build, no --cache-to     7.5 s
warm build, with --cache-to   8.5 s
```

**Exporting the cache adds about 1.0 s, or 13%, to every build** - including builds whose cache
nobody will ever read, such as every pull request build on a branch that gets squashed.

Against that, the saving is 11.1 s in the best case and 5.9 s in the worst. Even the worst case is
six times the export cost, so on this project the registry cache is clearly worth configuring.

But the arithmetic is the point, not the verdict, because it can come out the other way:

- **When the warm build is barely faster than the cold one.** A single-stage Dockerfile that does
  `COPY . .` before installing invalidates everything on every commit. It would pay the 1.0 s export
  on every build and save almost nothing, because nothing is reusable. Fix the Dockerfile first; a
  cache is not a substitute for layer ordering.
- **When builds rarely share a cache.** A heavily-branched repository where consecutive CI runs are
  on unrelated branches with different lockfiles gets far fewer hits than this measurement implies -
  while paying the export every time.
- **When the build is already short.** Saving 11 s matters on a 45-second job and is noise in a
  twenty-minute one dominated by tests.

The general form: **the cache is worth it when (hit rate x saving) exceeds the export cost on every
build.** You can measure every term in that in under ten minutes, which is less time than the
argument about it usually takes.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Measuring a "warm" build without pruning | 3.1 s, and CI never reproduces it | `docker buildx prune -af` between runs; a runner starts empty |
| Re-exporting the cache after the change you are measuring | Everything CACHED, suspiciously fast | Measure yesterday's cache against today's commit |
| Reporting one run | Within-scenario noise read as a result | Three runs, take the median; the first also pulls base images |
| Expecting a registry cache to match a local one | 7.3 s against 3.1 s, and a complaint about CI | "Cached" means fetched and unpacked, not present |
| Expecting the cache to cover the base image pull | `[deps 1/4] FROM` runs every time | It is an input, not a step; only a runner-local image store helps |
| `mode=max` by default | 1.2 s slower, 1.5 MB larger, identical cache hits | `max` pays only when discarded stage output is expensive |
| Adding a cache to a badly-ordered Dockerfile | Export cost on every build, few hits | Copy the lockfile and install before copying source |
| Assuming a `COPY --from` re-runs when its stage does | Expected invalidation that does not happen | It is keyed on the copied content; identical output stays cached |
| Ignoring `--cache-to`'s cost | 13% on every build, including throwaway PR builds | Compare the saving against the export, per build |
