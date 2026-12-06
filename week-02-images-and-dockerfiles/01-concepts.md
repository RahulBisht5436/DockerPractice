# Week 02 Concepts - Images and Dockerfile Authoring

## 1. In plain English: a Dockerfile is a recipe, and every step is saved

Think of building an image as cooking a dish while a photographer takes a picture after every single
step. Chop onions: photo. Add oil: photo. Fry: photo. Each photo is a complete snapshot of the dish at
that moment, not just the change.

Tomorrow you cook the same dish. The photographer checks: "Step 1, chop onions, exactly as before? Then
I already have that photo, skip ahead." It keeps skipping until it reaches the first step that differs,
and only then starts cooking again. Every step after that must be redone, because they all depend on
the one that changed.

That is the Docker build cache, and almost every Dockerfile best practice follows from it:

> **Put the things that rarely change at the top, and the things that change constantly at the bottom.**

Your application's source code changes fifty times a day. Its dependency list changes once a week. The
base operating system changes once a month. If your Dockerfile copies the source code *before*
installing dependencies, then every single code change throws away the dependency installation and
reinstalls everything. Reorder two lines and your builds go from ninety seconds to three.

## 2. In plain English: the build context

When you run `docker build -t myapp .`, that trailing dot is not decoration. It tells Docker: "take
everything in this directory, package it up, and send it to the build daemon."

Everything. Including `node_modules` with its 40,000 files. Including `.git` with your entire history.
Including that 2 GB dump file you forgot about and the `.env` with your database password.

Two problems follow. The first is speed: sending hundreds of megabytes before the build even starts is
pure waiting. The second is worse: if your Dockerfile says `COPY . .`, all of that ends up *inside the
image*, including the `.env` file, which anyone who pulls the image can read.

`.dockerignore` is the fix. It works like `.gitignore` and it is not optional.

## 3. Mental model: the build

```mermaid
graph TB
    subgraph client [Your machine]
        df[Dockerfile]
        ctx["Build context: the directory you passed"]
        di[".dockerignore filters the context"]
        ctx --> di
    end
    subgraph daemon [BuildKit]
        parse[Parse Dockerfile into a dependency graph]
        cache{"Is this step's cache key already known?"}
        exec[Execute the step, create a layer]
        reuse[Reuse the cached layer]
        img["Final image: layers + config + manifest"]
    end
    df --> parse
    di --> parse
    parse --> cache
    cache -->|hit| reuse
    cache -->|miss| exec
    reuse --> img
    exec --> img
```

Three things to take from this:

1. **The Dockerfile is parsed into a graph, not a list.** BuildKit can run independent steps in
   parallel and skip stages you did not ask for. This is why multi-stage builds (Week 06) are cheap.
2. **`.dockerignore` filters before transfer.** Ignored files are never sent and can never be copied.
3. **Cache decisions happen per instruction**, using a cache key, and a miss cascades to everything
   after it.

## 4. Technically speaking: instructions, and which ones create layers

```dockerfile
FROM node:20-alpine            # base image, starts a build stage
WORKDIR /app                   # sets cwd for later instructions; creates the dir
COPY package*.json ./          # copies from the build context
RUN npm ci --omit=dev          # executes a command, commits the result
ENV NODE_ENV=production        # environment variable, persists into containers
ARG BUILD_VERSION              # build-time variable, NOT present at runtime
EXPOSE 3000                    # metadata only
USER node                      # which UID subsequent instructions and the process run as
HEALTHCHECK CMD node health.js # how the runtime decides the container is healthy
LABEL org.opencontainers.image.source="https://github.com/me/repo"
ENTRYPOINT ["node"]            # the executable
CMD ["server.js"]              # default arguments to the entrypoint
```

**Layer-creating instructions**: `FROM`, `RUN`, `COPY`, `ADD`. These change the filesystem.

**Metadata-only instructions**: `WORKDIR`, `ENV`, `EXPOSE`, `LABEL`, `USER`, `CMD`, `ENTRYPOINT`,
`ARG`, `HEALTHCHECK`, `STOPSIGNAL`, `VOLUME`, `SHELL`, `ONBUILD`. These modify the image config, not
the filesystem. In modern Docker they produce zero-byte layers and you will see them as `0B` in
`docker history`.

This is why "minimise the number of layers" is dated advice. It mattered in 2015 when the limit was
127 layers and every layer had overhead. Today, what matters is *what is in the layers* and *how well
they cache*. Chaining 20 unrelated commands into one unreadable `RUN` to "save layers" makes the cache
worse, not better.

### `COPY` versus `ADD`

`COPY` copies files and directories. That is all it does, and that predictability is a feature.

`ADD` additionally: extracts local tar archives automatically, and can fetch remote URLs. Both
behaviours are surprising. Auto-extraction means `ADD archive.tar.gz /app` silently unpacks, which is
occasionally what you want and often not. URL fetching does not use the build cache properly, cannot
verify checksums without extra flags, and adds a network dependency to your build.

**Rule: use `COPY` unless you are deliberately extracting a local tarball.** To fetch a remote file,
use `RUN curl ... && echo "<sha256>  file" | sha256sum -c` so you get checksum verification and layer
caching you control. Every Dockerfile linter flags `ADD` with a URL for this reason.

### `RUN` and the shell

`RUN apt-get update` is shell form: it becomes `/bin/sh -c "apt-get update"`. `RUN ["apt-get", "update"]`
is exec form and runs without a shell, so no variable expansion, no pipes, no `&&`.

Two classic `RUN` mistakes:

```dockerfile
# WRONG: separate layers
RUN apt-get update
RUN apt-get install -y curl
```

The problem is subtle and is called **cache-busted package indexes**. If you later edit the second line
to add another package, Docker reuses the cached `apt-get update` layer, which may be weeks old and
reference package versions that no longer exist on the mirror. The build then fails with 404s, or
silently installs stale packages. Always combine them:

```dockerfile
# RIGHT
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates \
 && rm -rf /var/lib/apt/lists/*
```

`--no-install-recommends` avoids pulling in dozens of optional packages. The `rm -rf` of the apt lists
works *in this case* because it happens in the same layer: the lists are created and deleted before the
layer is committed, so they never enter the image. That is the only situation in which deleting helps.

## 5. Technically speaking: the build cache

### How the cache key is computed

For `RUN`, the cache key is the parent layer's digest plus the literal command string. Docker does not
and cannot know what the command does. `RUN apt-get upgrade -y` is therefore a cache hit forever, which
is exactly why "always run upgrade to stay patched" is wrong: the build will happily reuse a six-month
old layer. Patching comes from rebuilding on a newer base image, not from an `upgrade` line.

For `COPY` and `ADD`, the cache key includes a checksum of the **contents** of the files being copied
(plus their paths and metadata). Change one byte of one copied file and the layer is rebuilt. Touching a
file without changing its contents does not invalidate the cache, because contents are hashed, not
mtimes.

A cache miss cascades: every instruction after the first miss must re-execute, because each depends on
the filesystem state of the previous one.

### The canonical dependency-caching pattern

```dockerfile
# WRONG: any source change reinstalls all dependencies
FROM node:20-alpine
WORKDIR /app
COPY . .
RUN npm ci
CMD ["node", "server.js"]
```

```dockerfile
# RIGHT: dependencies cached independently of source
FROM node:20-alpine
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
CMD ["node", "server.js"]
```

The reasoning is identical in every ecosystem; only the filenames change:

| Ecosystem | Copy first | Then install | Then copy source |
| --- | --- | --- | --- |
| Node | `package.json`, `package-lock.json` | `npm ci` | `COPY . .` |
| Python | `requirements.txt` (or `pyproject.toml` + lock) | `pip install -r requirements.txt` | `COPY . .` |
| Java/Maven | `pom.xml` | `mvn dependency:go-offline` | `COPY src ./src` |
| Go | `go.mod`, `go.sum` | `go mod download` | `COPY . .` |
| Rust | `Cargo.toml`, `Cargo.lock` | `cargo fetch` | `COPY src ./src` |
| .NET | `*.csproj` | `dotnet restore` | `COPY . .` |

Measure it in exercise 1. On a real project the difference is typically 60 to 120 seconds per build,
multiplied by every build every developer runs every day.

### Why `npm ci` and not `npm install`

`npm install` can modify `package-lock.json` and will resolve versions that satisfy the ranges in
`package.json`, which means two builds a week apart can produce different dependency trees from
identical source. `npm ci` installs exactly what the lockfile specifies, fails if the lockfile and
manifest disagree, and deletes `node_modules` first. Deterministic builds require the `ci` form. The
same principle: `pip install -r requirements.txt` with pinned versions or a lock tool, `mvn -o` after
`go-offline`, `cargo build --locked`.

### What breaks the cache that you did not expect

- **Changing any earlier instruction**, including adding a `LABEL` near the top.
- **A new base image digest**, even with the same tag. `node:20-alpine` is a moving target.
- **`--no-cache`**, obviously, and `--pull`, which refreshes the base.
- **A different builder.** CI starts cold unless you wire up a cache backend (Week 08).
- **`ARG` values used in a later instruction.** Changing a build argument invalidates from its first use
  onwards, which is why `ARG BUILD_DATE` placed at the top of a file is a cache disaster: every build
  with a new timestamp rebuilds everything.

## 6. Technically speaking: `.dockerignore`

```
# .dockerignore
node_modules
npm-debug.log
.git
.gitignore
.env
.env.*
*.md
!README.md
Dockerfile*
.dockerignore
coverage
dist
.vscode
.idea
**/__pycache__
**/*.pyc
```

Four distinct benefits, and most people only know the first:

1. **Speed.** A context with `node_modules` and `.git` can be hundreds of megabytes. Excluding them
   makes the transfer near-instant.
2. **Correctness.** If `node_modules` is in the context and your Dockerfile does `COPY . .`, you copy
   the host's `node_modules` *over* the one installed inside the image. Those binaries were compiled for
   your laptop's OS and architecture. Native modules then fail at runtime with errors that look like
   corruption. This bug costs people entire afternoons.
3. **Security.** `.env`, `.aws/credentials`, private keys and `.git` (which contains every secret ever
   committed, including ones since "removed") must never enter an image. Anyone who can pull the image
   can read every layer.
4. **Cache stability.** Excluding files that churn without affecting the build (logs, coverage reports,
   editor state) stops them from invalidating `COPY` layers.

Note the syntax quirk: the pattern language is Go's `filepath.Match` plus `**`, and `!` negates. It is
*similar* to `.gitignore` but not identical, so verify rather than assume. The reliable way to verify is
to inspect what actually got copied:

```bash
docker build -t probe . && docker run --rm probe find /app -maxdepth 2
```

## 7. Technically speaking: `CMD` versus `ENTRYPOINT`

This is the most-misunderstood pair in the Dockerfile language, and a reliable interview question.

- **`ENTRYPOINT`**: what the container *is*. The executable.
- **`CMD`**: the *default arguments*, which the user can replace at `docker run` time.

The four combinations:

| Dockerfile | `docker run img` runs | `docker run img --flag` runs |
| --- | --- | --- |
| `CMD ["node", "server.js"]` | `node server.js` | `--flag` (CMD fully replaced) |
| `ENTRYPOINT ["node", "server.js"]` | `node server.js` | `node server.js --flag` (appended) |
| `ENTRYPOINT ["node"]` + `CMD ["server.js"]` | `node server.js` | `node --flag` (CMD replaced) |
| neither | the base image's defaults | the given command |

The practical rules:

- **Application images**: `ENTRYPOINT ["node"]` + `CMD ["server.js"]`, or just `CMD`. The common
  `CMD`-only form is fine and keeps `docker run myapp sh` working for debugging, which people value.
- **CLI tool images**: `ENTRYPOINT` with the tool, `CMD` with a sensible default argument such as
  `--help`. Then `docker run mytool --version` behaves exactly like the native binary. This is why
  `docker run hadolint/hadolint` behaves like hadolint.
- **Override at run time** with `--entrypoint`, which is the debugging escape hatch from Week 01.

### Shell form versus exec form: the signal bug

```dockerfile
CMD node server.js            # shell form -> /bin/sh -c "node server.js"
CMD ["node", "server.js"]     # exec form  -> node server.js directly
```

In shell form, PID 1 is `/bin/sh`, and your application is its child. `docker stop` sends `SIGTERM` to
PID 1. `sh` does not forward signals to children. Your application never learns it should shut down. Ten
seconds later, `SIGKILL` kills both.

Symptoms: every `docker stop` and every deployment takes exactly the grace period, in-flight requests
are dropped, and graceful-shutdown code appears "not to work."

**Always use exec form** for `CMD` and `ENTRYPOINT`. If you need shell features (variable expansion,
pipes), either use `exec` explicitly:

```dockerfile
ENTRYPOINT ["sh", "-c", "exec node server.js --port ${PORT}"]
```

(the `exec` builtin replaces the shell process, so your app becomes PID 1), or use a proper init such as
`tini` via `docker run --init`, which also solves zombie reaping for processes that spawn children.

### `STOPSIGNAL`

Some applications expect a different signal. Nginx, for instance, treats `SIGQUIT` as graceful shutdown
and `SIGTERM` as fast shutdown. `STOPSIGNAL SIGQUIT` makes `docker stop` do the graceful thing. It is a
one-line change that people rarely know about.

## 8. Technically speaking: `ARG` versus `ENV`

```dockerfile
ARG NODE_VERSION=20              # build time only
FROM node:${NODE_VERSION}-alpine # ARGs before FROM can be used in FROM

ARG BUILD_VERSION                # must be re-declared after FROM to use in the stage
ENV APP_VERSION=${BUILD_VERSION} # promote into the runtime environment
```

| | `ARG` | `ENV` |
| --- | --- | --- |
| Available during build | Yes | Yes |
| Available at runtime in the container | **No** | Yes |
| Set from the CLI | `--build-arg K=V` | `-e K=V` at run time |
| Visible in `docker history` | **Yes** | Yes |
| Overridable at run time | No | Yes |
| Scope | Per stage; re-declare after each `FROM` | Rest of the stage and the container |

**Neither is safe for secrets.** `ARG` feels safe because the value is "only for the build," but
`docker history` prints build arguments, and anyone with the image can read them. `ENV` is worse: it is
in the image config, in `docker inspect`, and in every process's environment.

The correct mechanism is BuildKit secret mounts, which never land in a layer:

```dockerfile
# syntax=docker/dockerfile:1
RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci
```

```bash
docker build --secret id=npmrc,src=$HOME/.npmrc -t myapp .
```

Week 07 covers runtime secrets properly. The takeaway now: if you ever see `ARG GITHUB_TOKEN` in a
Dockerfile, that token is compromised the moment the image is shared.

A second `ENV` trap worth knowing: `ENV` applies to *every* subsequent layer and to the running
container. `ENV DEBIAN_FRONTEND=noninteractive` is a common mistake for this reason; it silently
changes the behaviour of anyone who later runs `apt` inside the container. Scope it to the one command
instead: `RUN DEBIAN_FRONTEND=noninteractive apt-get install -y ...`.

## 9. Technically speaking: metadata, labels and tags

### OCI labels

```dockerfile
LABEL org.opencontainers.image.source="https://github.com/acme/api" \
      org.opencontainers.image.description="Orders API" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.version="${APP_VERSION}"
```

These are standardised keys from the OCI image spec. They are not decoration: `image.source` is what
makes GitHub link a package to its repository, and `image.revision` is how you answer "which commit is
this running?" during an incident. A fleet without `revision` labels makes incident forensics guesswork.

Put labels **late** in the Dockerfile. They are cheap to produce but they are an instruction, so a label
containing a build timestamp placed early invalidates the cache for everything below it.

### Tagging

A tag is a mutable pointer to an immutable digest. Useful conventions:

```
registry.example.com/team/service:1.4.2          # semantic version, immutable by policy
registry.example.com/team/service:1.4            # moving minor pointer
registry.example.com/team/service:sha-9f2c1ab    # exact commit, the real identity
registry.example.com/team/service:main           # latest build of a branch, never deployed
```

Deploy by digest or by immutable tag. `latest` is not a version (Week 01, question 13).

### Reading `docker history`

```bash
docker history --no-trunc --format '{{.Size}}\t{{.CreatedBy}}' myapp:1.0
```

This shows each layer's size and the instruction that created it, newest first. It is the primary tool
for answering "why is this image 1.2 GB?" Expect to find: a `RUN apt-get install` that pulled in 400 MB
of recommended packages, a `COPY . .` that included `node_modules` or `.git`, a cache directory that was
never cleaned, or build tooling that should have been left behind in a build stage.

Important caveat: `docker history` shows the *image's* layer sizes. If a later layer deletes a file, the
earlier layer still carries it, so `du` inside a running container reports less than the image size.
That discrepancy is the single clearest demonstration that deletions do not shrink images.

## 10. Common pitfalls

**"I added `rm -rf /var/cache` and the image is the same size."**
Correct, because the deletion is in a later layer. The data is still in the earlier layer. Clean up in
the *same* `RUN`, or use a multi-stage build (Week 06).

**"My build is slow every time even though nothing changed."**
Look for `COPY . .` above the dependency install, an `ARG` with a timestamp near the top, a `LABEL` with
a build date near the top, or `--no-cache` left in a script.

**"The image works on my laptop and crashes in CI with a native module error."**
`node_modules` was copied from the host because it was not in `.dockerignore`.

**"`docker stop` always takes 10 seconds."**
Shell-form `CMD`, so PID 1 is `sh`. Switch to exec form.

**"My `ENV` is ignored."**
Run-time `-e` overrides image `ENV`, and Compose `environment:` overrides it too. Check the effective
value with `docker inspect -f '{{json .Config.Env}}'`.

**"`WORKDIR` did not change directory."**
You used `RUN cd /app`. Each `RUN` is a fresh shell; `cd` does not persist. Use `WORKDIR`.

**"My multi-line `RUN` fails only in CI."**
Windows CRLF line endings. Add a `.gitattributes` with `* text=auto eol=lf` for shell scripts and
Dockerfiles.

## 11. Self-check questions

1. Which Dockerfile instructions create filesystem layers?
2. Why does `COPY package.json ./` before `RUN npm ci` make builds faster?
3. What exactly goes into the cache key for a `COPY` instruction?
4. Why is `RUN apt-get upgrade -y` in a Dockerfile a bad idea?
5. Name two things `.dockerignore` protects you from besides slow builds.
6. `ENTRYPOINT ["echo"]` and `CMD ["hello"]`. What does `docker run img world` print?
7. Why does shell-form `CMD` break graceful shutdown?
8. Where can someone read the value you passed to `--build-arg`?
9. Why does `docker history` report a bigger size than `du -sh /` inside the container?
10. What is the difference between `npm install` and `npm ci`, and why does a Dockerfile care?

## 12. Where this goes next

Week 03 moves from building images to keeping data alive: volumes, bind mounts and the reason your
containerized Postgres lost everything. Week 06 returns to Dockerfiles with multi-stage builds, which
is where the size problems you diagnosed this week actually get solved.

---

Resources: [02-resources.md](02-resources.md) | Commands: [03-cheatsheet.md](03-cheatsheet.md) |
Practice: [exercises/](exercises/) | Interview prep: [interview-questions.md](interview-questions.md)
