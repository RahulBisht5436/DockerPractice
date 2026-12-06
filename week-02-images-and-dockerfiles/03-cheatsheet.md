# Week 02 Cheatsheet - Dockerfile Instructions and Build Flags

## Instruction reference

| Instruction | Creates a layer | Purpose | Gotcha |
| --- | --- | --- | --- |
| `FROM image:tag [AS name]` | Yes | Base image, starts a stage | Pin the tag; `AS` names the stage for multi-stage |
| `RUN cmd` | Yes | Execute at build time | Combine related commands; clean up in the same layer |
| `COPY src dst` | Yes | Copy from the build context | Prefer over `ADD`; `--from` copies from another stage |
| `ADD src dst` | Yes | Copy + auto-extract tars + fetch URLs | Avoid unless extracting a local tarball |
| `WORKDIR /path` | No | Set cwd for later instructions | Use instead of `RUN cd`; creates the directory |
| `ENV K=V` | No | Environment variable, build and runtime | Applies to all later layers and the container |
| `ARG K[=default]` | No | Build-time variable | Not available at runtime; visible in `docker history` |
| `EXPOSE port` | No | Document the listening port | Publishes nothing |
| `USER user[:group]` | No | UID/GID for later instructions and the process | The user must exist; create it with `RUN` first |
| `CMD [...]` | No | Default command or arguments | Overridden by `docker run` arguments |
| `ENTRYPOINT [...]` | No | The executable | Overridden only by `--entrypoint` |
| `LABEL k=v` | No | Metadata | Place late so it does not break the cache |
| `HEALTHCHECK CMD ...` | No | How the runtime tests health | Runs inside the container; needs the tool present |
| `VOLUME /path` | No | Declare a mount point | Creates an anonymous volume if none is supplied; often surprising |
| `STOPSIGNAL SIGQUIT` | No | Signal used by `docker stop` | Needed for Nginx-style graceful shutdown |
| `SHELL ["pwsh","-c"]` | No | Change the shell used by shell form | Mainly for Windows containers |
| `ONBUILD instr` | No | Deferred instruction for child images | Confusing; avoid in new work |

## Shell form versus exec form

```dockerfile
RUN echo "hello"                  # shell: /bin/sh -c 'echo "hello"'
RUN ["echo", "hello"]             # exec: no shell, no variable expansion

CMD node server.js                # shell form: PID 1 is sh. BREAKS SIGTERM.
CMD ["node", "server.js"]         # exec form: PID 1 is node. CORRECT.

ENTRYPOINT ["sh", "-c", "exec node server.js --port ${PORT}"]   # shell features AND correct PID 1
```

Rule: **exec form for `CMD` and `ENTRYPOINT`, always.** Shell form is fine for `RUN`, where you usually
want `&&` and pipes.

## `CMD` + `ENTRYPOINT` combinations

```dockerfile
ENTRYPOINT ["echo"]
CMD ["hello"]
```

```bash
docker run img              # echo hello
docker run img world        # echo world         (CMD replaced)
docker run --entrypoint ls img /      # ls /     (ENTRYPOINT replaced)
```

```bash
# Inspect what an image will actually run
docker inspect -f 'entrypoint={{.Config.Entrypoint}} cmd={{.Config.Cmd}}' IMAGE
```

## The dependency-caching pattern

```dockerfile
FROM node:20-alpine
WORKDIR /app
COPY package.json package-lock.json ./   # changes rarely
RUN npm ci --omit=dev                    # expensive, now cached
COPY . .                                 # changes constantly, cheap
CMD ["node", "server.js"]
```

## Package manager idioms

```dockerfile
# Debian/Ubuntu
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates \
 && rm -rf /var/lib/apt/lists/*

# Alpine
RUN apk add --no-cache curl ca-certificates

# Node
RUN npm ci --omit=dev && npm cache clean --force

# Python
RUN pip install --no-cache-dir -r requirements.txt

# Go
RUN go mod download && go build -o /out/app ./cmd/app
```

`--no-cache` (apk), `--no-cache-dir` (pip) and `npm cache clean` all exist for the same reason: package
managers write caches that you do not want committed into a layer.

## `.dockerignore` template

```
.git
.gitignore
.dockerignore
Dockerfile*
docker-compose*.yml
node_modules
npm-debug.log*
coverage
dist
build
.env
.env.*
!.env.example
**/__pycache__
**/*.py[cod]
.venv
target
*.md
!README.md
.vscode
.idea
.DS_Store
```

## Build commands

```bash
docker build -t name:tag .
docker build -t name:tag -f docker/Dockerfile.api .     # custom Dockerfile, context is still .
docker build --no-cache -t name:tag .                   # ignore the cache entirely
docker build --pull -t name:tag .                       # refresh the base image first
docker build --progress=plain -t name:tag .             # full, non-collapsed output
docker build --build-arg VERSION=1.2.3 -t name:tag .
docker build --target builder -t name:tag .             # stop at a named stage (Week 06)
docker build --secret id=npmrc,src=$HOME/.npmrc -t name:tag .   # BuildKit secret, never in a layer
docker build -t name:tag - < Dockerfile                 # no context at all
```

`--progress=plain` is the flag to reach for whenever a build fails and the collapsed output hides the
error.

## Inspecting images

```bash
docker images
docker image ls --filter "dangling=true"
docker history IMAGE
docker history --no-trunc --format '{{.Size}}\t{{.CreatedBy}}' IMAGE
docker image inspect IMAGE
docker image inspect -f '{{json .Config.Labels}}' IMAGE
docker image inspect -f '{{.Architecture}}/{{.Os}}' IMAGE
docker image inspect -f '{{range .RootFS.Layers}}{{println .}}{{end}}' IMAGE
```

## Tagging and moving images

```bash
docker tag myapp:1.0 myapp:latest
docker tag myapp:1.0 ghcr.io/me/myapp:1.0
docker push ghcr.io/me/myapp:1.0
docker pull myapp@sha256:abc123...          # pull by digest, fully reproducible
docker image inspect -f '{{index .RepoDigests 0}}' myapp:1.0    # find the digest
```

## Linting

```bash
docker run --rm -i hadolint/hadolint < Dockerfile
docker run --rm -i hadolint/hadolint hadolint --ignore DL3008 - < Dockerfile
```

Frequently seen rules and what they mean:

| Rule | Meaning |
| --- | --- |
| DL3002 | Last `USER` should not be root |
| DL3003 | Use `WORKDIR` instead of `cd` |
| DL3007 | Do not use `:latest` |
| DL3008 | Pin versions in `apt-get install` |
| DL3009 | Delete the apt lists after installing |
| DL3015 | Use `--no-install-recommends` |
| DL3018 | Pin versions in `apk add` |
| DL3020 | Use `COPY` instead of `ADD` for files |
| DL3025 | Use JSON (exec) notation for `CMD`/`ENTRYPOINT` |
| DL4006 | Set `SHELL` with `-o pipefail` before using a pipe in `RUN` |

## Measuring what you changed

```bash
# Build time
time docker build -t app:v1 .

# Context size actually sent
docker build --progress=plain -t app:v1 . 2>&1 | Select-String "transferring context"

# Image size
docker images app --format '{{.Tag}}\t{{.Size}}'

# Which layer is the problem
docker history app:v1 --format '{{.Size}}\t{{.CreatedBy}}' | Select-Object -First 15

# Filesystem waste, interactively
docker run --rm -it -v /var/run/docker.sock:/var/run/docker.sock wagoodman/dive:latest app:v1
```

(Use `grep` and `head` instead of `Select-String` and `Select-Object` on bash.)

## Quick decision table

| Question | Answer |
| --- | --- |
| `COPY` or `ADD`? | `COPY`, unless extracting a local tarball |
| `CMD` or `ENTRYPOINT`? | `CMD` for apps; `ENTRYPOINT` + `CMD` for CLI tools |
| Shell or exec form? | Exec form for `CMD`/`ENTRYPOINT`; shell form is fine for `RUN` |
| `ARG` or `ENV`? | `ARG` for build-only values, `ENV` for runtime config, neither for secrets |
| `npm install` or `npm ci`? | `ci` in images, always |
| Where do labels go? | Late in the file |
| Where does `COPY . .` go? | After dependency installation |
| Does `rm -rf` shrink the image? | Only within the same `RUN` |
