# Exercise 4 - Explanation

## Task 1: `ARG` in `FROM`, and the scope rule

```dockerfile
ARG NODE_VERSION=20
FROM node:${NODE_VERSION}-alpine
ARG NODE_VERSION          # <-- re-declared, and this line is the whole lesson
```

An `ARG` declared **before** the first `FROM` lives in a special pre-stage scope. It can be used in
`FROM` lines, and it is **not** visible inside any build stage until re-declared. Omit the re-declaration
and `${NODE_VERSION}` silently expands to an empty string, which is worse than an error because the build
succeeds with a wrong value.

Prove it:

```dockerfile
ARG NODE_VERSION=20
FROM node:${NODE_VERSION}-alpine
RUN echo "version is [${NODE_VERSION}]"     # version is []
```

The same rule applies per stage in a multi-stage build: each stage needs its own `ARG` re-declaration.
This is a frequent cause of "the variable works in stage one but is empty in stage two" in Week 06.

Why parameterise the base version at all: it lets CI build and test against the next major version
without editing the Dockerfile, which is how you de-risk runtime upgrades. The caveat is that changing
the build argument invalidates the cache from `FROM` onwards, so it is a full rebuild every time the
value changes. That is correct and unavoidable, since the base genuinely changed.

## Task 2 and 3: promoting build metadata into the image

```dockerfile
ARG APP_VERSION=0.0.0-dev
ARG GIT_SHA=unknown
ENV APP_VERSION=${APP_VERSION} \
    GIT_SHA=${GIT_SHA}
```

`ARG` does not survive into the container. If the application needs to report its own version at
runtime, the value must be promoted into an `ENV`. This is the standard pattern and the reason both
instructions exist.

Note the deliberate defaults: `0.0.0-dev` and `unknown`. A local build is then obviously a local build,
and a production image showing `"gitSha": "unknown"` is a visible signal that the pipeline failed to pass
the value. Defaults that look like real values hide bugs.

### Why `org.opencontainers.image.revision` matters more than it looks

These are standardised OCI annotation keys, not arbitrary labels, and two of them do real work:

- `image.source` is what makes GitHub and GitLab link a published package back to its repository.
- `image.revision` answers "which commit is this?" during an incident, with one command:
  ```bash
  docker inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' IMAGE
  ```

Without a revision label, identifying what is running in production means correlating image digests
against CI logs, under time pressure, at 3am. A fleet with revision labels turns that into a one-liner.
This is the cheapest possible investment in incident response.

### Why labels go at the bottom

`LABEL` is metadata, but it is still an instruction with a cache key. A label containing a git SHA or a
build timestamp near the top of the Dockerfile changes on every commit and invalidates every layer below
it, including the dependency install. Putting labels last means they cost one trivial layer rebuild.

This is a specific case of the general rule from exercise 1: sort instructions by how often their input
changes. A git SHA changes most frequently of anything in the file, so it belongs last.

## Task 5: the leak demonstration

```bash
docker build --build-arg FAKE_TOKEN=sk-test-leak-me -t week02-app:leaky .
docker history --no-trunc week02-app:leaky | grep sk-test-leak-me
```

The value comes straight back out. `docker history` records the build instructions including expanded
build arguments, and `docker inspect` exposes the image config. Anyone who can pull the image can read
it; they do not even need to run it.

**The three things people wrongly believe about `ARG` secrets:**

1. *"It is build-time only, so it is gone."* The **value** is not in the filesystem, but it is in the
   image **metadata**, which ships with the image.
2. *"I can delete it in a later layer."* There is nothing to delete; it is in the history, not the
   filesystem.
3. *"It is a private registry, so it is fine."* A private registry limits who can pull. It does not
   limit what a leaked pull credential, a misconfigured mirror, a CI artifact store, or a laptop image
   cache exposes. Defence in depth means not putting the secret there in the first place.

### The correct mechanism

```dockerfile
# syntax=docker/dockerfile:1
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci
```

```bash
docker build --secret id=npmrc,src=$HOME/.npmrc -t myapp .
```

The secret is mounted into that single `RUN` as a tmpfs file, is readable by the command, and is never
committed to a layer or recorded in the history. For private git dependencies, the equivalent is
`RUN --mount=type=ssh ...` with `docker build --ssh default`.

And the operational rule: **if a credential ever reaches a published image, rotate it.** You cannot
un-publish an image reliably. Deleting a tag does not remove pulled copies, registry mirrors, cached
layers on build nodes, or anyone's local image store.

## Task 6: what a tag actually is

```bash
docker images week02-app --format '{{.Tag}}\t{{.ID}}'
1.2.0        a1b2c3d4e5f6
1.2          a1b2c3d4e5f6
sha-9f2c1ab  a1b2c3d4e5f6
latest       a1b2c3d4e5f6
```

Four names, one image ID. A tag is a **mutable pointer to an immutable digest**, like a git branch
pointing at a commit. Tagging costs nothing and copies nothing.

The consequences follow directly:

- `latest` is a pointer someone can move. It is not a version. (Week 01, question 13.)
- `1.2` is a pointer you intend to move as patches land, so it is convenient but not reproducible.
- `sha-9f2c1ab` is tied to a commit and should never move. This is the tag that makes rollback
  mechanical.
- The only truly immutable reference is the digest: `week02-app@sha256:...`. Find it with
  `docker image inspect -f '{{index .RepoDigests 0}}'` after a push.

### A workable tagging convention

| Tag | Moves? | Used for |
| --- | --- | --- |
| `sha-<short-sha>` | never | the real identity; what deployments reference |
| `1.4.2` | never (enforce immutable tags in the registry) | human-facing releases |
| `1.4` | yes | "give me the latest patch of 1.4" |
| `main` | yes | latest build of the default branch; never deployed |
| `latest` | yes | convenience for `docker run` demos only |

Deploy by digest or by `sha-` tag. Many registries (ECR, GAR, Harbor, GHCR) support **immutable tag**
policies that reject a push overwriting an existing tag; turning that on for release tags is a one-time
configuration change that removes an entire class of "we rolled back but got the same bug" incident.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `ARG` not re-declared after `FROM` | Variable expands to empty, build succeeds anyway | Re-declare in each stage |
| Expecting `ARG` at runtime | `process.env.APP_VERSION` is undefined | Promote with `ENV` |
| Secrets in `ARG` or `ENV` | Recoverable from the image forever | BuildKit secret mounts; rotate what leaked |
| `LABEL` with a SHA near the top | Full rebuild on every commit | Labels last |
| `ENV DEBIAN_FRONTEND=noninteractive` | Leaks into the running container's environment | Scope it to one `RUN` |
| Treating `latest` as a version | Non-reproducible deploys and rollbacks | Pin, and deploy by digest |
| Assuming a tag copies the image | Confusion about disk usage | Tags are pointers |
