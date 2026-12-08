# Exercise 4 - Explanation

## The measurements

Each number is a full `docker build` after a dependency change (the manifests' layer missed the cache),
six runs alternating lockfile A and B:

```
== small dependency tree ==
Dockerfile.nocache (small):            4164 3501 3702 4000 3959 3738 (ms)
Dockerfile.cache (small):              4299 3894 4601 3948 4207 3845 (ms)
Dockerfile.cache-revalidate (small):   4518 3935 4942 3898 4264 3943 (ms)
== heavy dependency tree ==
Dockerfile.nocache (heavy):            11728 8488 8309 8457 8441 8099 (ms)
Dockerfile.cache (heavy):              8046 6934 7693 7308 7822 7012 (ms)
Dockerfile.cache-revalidate (heavy):   7839 6885 7935 6783 8398 6979 (ms)
  image size: 78.6 MB, npm cache inside the image: [] (all variants)
== proof the cache mount is real: install the heavy tree with NO network ==
  with the cache mount: added 259 packages in 3s
  without it: code ENOTCACHED
== what --no-cache does to a cache mount ==
  write 5 MB:               5.0M  /cache
  read, next build:         5.0M  /cache
  read, with --no-cache:    4.0K  /cache
  read, next normal build:  4.0K  /cache
```

| Dependency tree | Median without | Median with | Saved |
| --- | --- | --- | --- |
| Small (83 packages) | 3.8 s | 4.1 s | Nothing (within noise) |
| Heavy (259 packages) | 8.4 s | 7.5 s | About 1 s (11 %) |

## Why so little?

This is the most useful result of the week, because it is not what tutorials promise.

A cache mount saves **downloads**. It does not save extracting tarballs into `node_modules`, linking
binaries, running install scripts, or the fixed cost of the build itself (sending the context, exporting
and unpacking the image). On this machine:

- Downloading 259 packages from the npm registry took about 1 second. The connection is fast and the
  registry is served from a nearby CDN.
- The rest of `npm ci` (about 3 seconds, the same as the offline install) is extraction and linking, which
  happens either way.
- Every build also paid about 3 seconds that has nothing to do with npm: the timings for the small tree
  are mostly that.

`--prefer-offline` made no measurable difference: npm's revalidation requests are small and were fast
here.

## When cache mounts matter far more

- **Slow or metered networks**: a laptop on hotel Wi-Fi, a corporate proxy, a registry on another
  continent. Downloads dominate, and the cache removes almost all of them.
- **Large trees**: real applications with 1,000 to 2,000 packages and several hundred megabytes of
  tarballs.
- **Languages with expensive compilation**: Go's build cache (`/root/.cache/go-build`) and module cache
  (`/go/pkg/mod`), Rust's `target/` and registry, Maven's `~/.m2`, and pip wheels built from source. There
  the cache saves CPU time, not just downloads, and the effect is often minutes.
- **Frequent dependency changes**, where the layer cache misses often.

## When they do not help at all

- **Fresh CI runners.** A cache mount lives in one builder's local storage. An ephemeral runner starts
  with an empty builder, so every CI build is the cold case. CI needs the layer cache exported to a
  registry or the CI system's cache (`--cache-to` / `--cache-from`, `type=gha`), which is Week 08.
- **After `--no-cache`.** Measured above: on this builder (BuildKit v0.29), `--no-cache` ran with an
  **empty** cache mount, and the following normal build still found it empty. `--no-cache-filter` on the
  stage behaves the same way (tested separately: 5.0M before, 4.0K during and after). Use `--no-cache` to debug, never in a pipeline you expect to be fast.
- **After builder garbage collection**: cache mounts are reclaimable cache, pruned by
  `docker builder prune` and by the builder's storage limit.

## Proof, not assumption

The first version of this measurement used `--no-cache-filter deps` to force the install to re-run, and
reported that the cache mount was slower. The offline test showed why: the mount was empty on every
build, because that flag resets it. The fix was to invalidate the layer the way a real change does (the
manifests change), which is what `measure-install.sh` now does. The lesson generalises: **verify that a
cache is being used before measuring what it saves**. `RUN --network=none` with an offline install is a
cheap, definitive check.

## Details of the solution Dockerfile

```dockerfile
RUN --mount=type=cache,target=/root/.npm,sharing=locked \
    npm ci --omit=dev --no-audit --no-fund --prefer-offline
```

- `target` is npm's cache directory for the build user (`npm config get cache` reports `/root/.npm`).
  A different user, or a custom `npm_config_cache`, needs a different target.
- No `npm cache clean --force`: the cache is not in the layer anyway, and cleaning it would empty the
  mount.
- `sharing=locked` makes concurrent builds on the same builder take turns instead of writing to the same
  cache at once. `shared` (the default) is fine for caches designed for concurrent writers; `private` gives
  each concurrent build its own copy.
- The `id` defaults to the target path, so every Dockerfile on this builder that mounts `/root/.npm`
  shares one cache. Set `id=` explicitly to keep caches apart.
- Identical image sizes with and without the mount (63.8 MB and 78.6 MB) show the cache never reaches a
  layer, which is also why it cannot leak anything into the image.

## Common mistakes

| Mistake | Consequence | Fix |
| --- | --- | --- |
| Wrong `target` for the package manager or user | Cache silently unused | Check the tool's cache path in the image |
| `npm cache clean` after a cache-mounted install | Empties the mount | Remove it |
| Measuring with `--no-cache` | Every build is cold | Invalidate layers by changing inputs |
| Expecting cache mounts to speed up CI | No change on ephemeral runners | Export the layer cache (Week 08) |
| Assuming the saving without measuring | Complexity for nothing | Measure on your network and your tree |
