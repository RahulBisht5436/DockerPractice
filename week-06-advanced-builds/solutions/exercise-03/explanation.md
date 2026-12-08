# Exercise 3 - Explanation

## The run

```
== 1. build each target ==
stages that ran in the default (prod) build: base deps-prod prod
'npm test' in the prod build log: 0 lines
no --target builds the same layers as --target prod: yes
== 2. what each target contains ==
  target size      packages  supertest  user   command
  dev    65.1MB    100       present    node   ["node","--watch","server.js"]
  test   65.1MB    100       present    root   ["node"]
  prod   63.8MB    82        absent     node   ["node","server.js"]
prod: require('supertest') -> Cannot find module 'supertest'
prod: test files present -> none
== 3. the test target is a gate ==
rebuild test with unchanged inputs: CACHED
rebuild with --no-cache-filter test: pass 4 fail 0
with a failing test: build exit code 1; pass 4 fail 1
  ERROR: failed to build: failed to solve: process "/bin/sh -c npm test" did not complete successfully: exit code: 1
  image week06-node:test-broken exists: no
the prod build from the same broken context still succeeds: yes
```

## The stage graph

```mermaid
graph TD
    base["base<br/>node:24-alpine@sha256, manifests"] --> dd["deps-dev<br/>npm ci"]
    base --> dp["deps-prod<br/>npm ci --omit=dev"]
    dd --> dev["dev<br/>source, node --watch"]
    dd --> test["test<br/>source, RUN npm test"]
    dp --> prod["prod (last, default)<br/>node_modules + server.js"]
```

**BuildKit builds only the stages the target needs.** The default build (the last stage, `prod`) ran
`base`, `deps-prod` and `prod`. It never installed devDependencies and never ran tests. That makes
targets cheap: you can add stages for linting, documentation or SBOM generation without slowing down the
production build. (The legacy builder, `DOCKER_BUILDKIT=0`, built every stage up to the target, in file
order.)

**`prod` comes from `deps-prod`, never from `deps-dev`.** That structural rule, rather than a cleanup step,
is what guarantees `supertest` cannot reach production. If `prod` were `FROM deps-dev` followed by
`npm prune --omit=dev`, one mistake in the prune would ship test tooling; with separate dependency stages,
there is nothing to forget.

## Proving the contents

- `prod` has 82 top-level entries in `node_modules` against `dev`'s 100, no `test/` directory, and
  `require('supertest')` fails. A test that **must fail** is stronger evidence than a listing that happens
  not to show something.
- The size difference is only 1.3 MB here because `supertest` is small. In real projects the dev
  dependencies (TypeScript, ESLint, Jest, bundlers) are often larger than the production ones.
- `dev` runs as `node` with the source owned by `node` (`COPY --chown`), so Compose's `develop.watch`
  (Week 05) can sync files into it.

## The test target as a gate

`RUN npm test` makes the test result part of the build: a failing test fails the build with a non-zero
exit code and produces no image. `CMD ["npm", "test"]` would only run tests when someone runs the image,
and a build would succeed with broken code.

Two consequences to understand:

1. **Tests are cached like any other step.** With identical inputs, the second build printed `CACHED` and
   did not run the tests. That is correct (same inputs, same result) and fast, but it surprises people
   chasing flaky tests. `--no-cache-filter test` forces that stage to run again.
2. **`docker build .` is not a test gate.** The default target does not depend on `test`, so the
   production image built successfully from a context with a failing test. A CI pipeline that only runs
   `docker build .` ships untested code. Two fixes:
   - Run both in CI: `docker build --target test .` must pass before `docker build .` (or `docker
     buildx bake` with both targets in a group).
   - Make `prod` depend on `test`, for example with `COPY --from=test /app/package.json /tmp/tested`, so
     the production build cannot complete without the tests. This costs test time on every production
     build, and couples the two.

The first is more common, because the test stage often needs services (a database) that a plain image
build cannot provide; those tests run against the built image instead (Week 08).

## Why the test stage runs as root

The `test` stage is never run as a container, so it has no `USER` and no meaningful `CMD`; it inherits
`node` as its `CMD` from the base image. Tests that need a non-root user (for file permission tests,
for example) should set `USER node` before `RUN npm test`.

## Common mistakes

| Mistake | Consequence | Fix |
| --- | --- | --- |
| `prod` built `FROM` the dev dependencies stage | Test tooling in production | Separate `deps-prod` stage |
| `CMD npm test` instead of `RUN npm test` | Build succeeds with failing tests | `RUN` in the test stage |
| A stage after `prod` | `docker build .` builds the wrong thing | Keep `prod` last |
| CI runs only `docker build .` | Untested images shipped | Build `--target test` first |
| Expecting cached tests to re-run | "My flaky test passed" | `--no-cache-filter test` |
| `COPY . .` with no `.dockerignore` | Host `node_modules` overwrites the installed one | `.dockerignore` |
