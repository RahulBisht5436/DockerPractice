# Exercise 3 - Explanation

## The Dockerfile, line by line

```dockerfile
FROM node:20-alpine
```

Every image starts from a base. `node:20-alpine` is an official image containing Node 20 on Alpine
Linux. Two decisions are embedded here:

- **`20` rather than `latest`**: a major version you have actually tested against. In Week 06 you will
  tighten this further to a patch version or a digest.
- **`-alpine` rather than the default**: roughly 130 MB versus roughly 1.1 GB. Alpine uses musl libc
  instead of glibc, which is fine for this dependency-free app but can break native modules. Knowing
  *when* Alpine is the wrong choice is a Week 06 topic; right now it is the right choice.

```dockerfile
WORKDIR /app
```

Sets the working directory for every subsequent `COPY`, `RUN` and `CMD`, and creates it if missing.
Use it instead of `RUN mkdir /app && cd /app`, because `cd` in a `RUN` does not persist: each
instruction runs in its own layer and its own shell.

`/app` is a convention, not a requirement. What matters is that you do not dump application files into
`/` and that the path is predictable.

```dockerfile
COPY package.json ./
COPY server.js ./
```

Copies from the **build context** (the directory you passed as `.` to `docker build`) into the image.

Why two separate `COPY` lines instead of `COPY . .`? For this exercise either works, but copying
specific files is the safer habit: `COPY . .` sweeps in whatever happens to be in the directory,
including `node_modules`, `.git`, `.env` files and build output. That makes images larger, slower to
build, and occasionally leaks secrets. Week 02 introduces `.dockerignore`, which is the real solution.

```dockerfile
EXPOSE 3000
```

**Documentation.** It records the port the image expects to serve on, so that humans reading the
Dockerfile and tools like `docker run -P` know what to do. It opens nothing. If you take one thing from
this exercise: `EXPOSE` does not publish a port. This is a frequent interview question precisely because
so many people believe otherwise.

```dockerfile
CMD ["node", "server.js"]
```

The default command, run as PID 1. The **exec form** (a JSON array) runs the binary directly. The shell
form (`CMD node server.js`) runs `/bin/sh -c "node server.js"`, which makes `sh` PID 1, and `sh` does not
forward `SIGTERM` to its child. The visible consequence: `docker stop` appears to hang for 10 seconds
and then the process is `SIGKILL`ed, so your graceful-shutdown handler never runs.

Test it yourself. With the exec form:

```bash
docker run -d --name t week01-app:1.0
time docker stop t          # fast, and `docker logs t` shows "SIGTERM received"
```

The `server.js` in this repository has a `SIGTERM` handler specifically so you can see this work.

## The build

```bash
docker build -t week01-app:1.0 .
```

- `-t name:tag` names the image. Without it you get a dangling image identified only by a hash.
- The trailing `.` is the **build context**: the directory whose contents are sent to the daemon. It is
  not "build the Dockerfile here"; the Dockerfile is found at `./Dockerfile` by default, but the dot is
  about *context*. Running `docker build -t x /` would try to send your entire filesystem to the daemon,
  which is the classic "why is my build hanging at 'sending build context'" mistake.

Watch the output: each instruction produces a step. Build it a second time with no changes and the
steps report `CACHED`. Layer caching is the entire subject of Week 02.

## What tasks 5 and 6 prove

**Task 5 - two containers, one image.** `/info` returns a different `hostname` for each container
because the hostname defaults to the container ID, and each container has its own UTS namespace. Same
image, same code, same filesystem content, but two completely independent running instances with their
own PID, network and filesystem views. This is the class/object relationship made observable, and it is
why horizontal scaling with containers is trivial: run more of them.

Note also that both containers listen on container port 3000 without conflict, while the host ports
had to differ (3000 and 3001). Host ports are a global, contended resource; container ports are not.

**Task 6 - configuration via environment variables.** The greeting changed without rebuilding the
image. This is the right pattern: **one image, many environments.** The image is the artifact you
tested; the environment supplies the configuration. Baking configuration into the image means you need
a separate image per environment, which means the thing you tested in staging is not the thing you ship
to production.

The limit of this pattern, which Week 07 addresses: environment variables are the right home for
*configuration*, not for *secrets*. `docker inspect` shows every environment variable in plain text, as
do orchestrator APIs and crash dumps. Passwords belong in a secrets mechanism.

## Why this Dockerfile is not production-ready

Deliberately so. What is wrong with it, and where it gets fixed:

| Problem | Consequence | Fixed in |
| --- | --- | --- |
| No `.dockerignore` | Context bloat, possible secret leakage | Week 02 |
| Copying source before installing dependencies | Cache invalidated on every code change | Week 02 |
| No `npm ci` / lockfile discipline | Non-reproducible dependency tree | Week 02 |
| Runs as root | Privilege escalation surface | Week 07 |
| No `HEALTHCHECK` | Orchestrator cannot tell healthy from merely running | Week 07 |
| Single stage | Ships build tooling in the runtime image | Week 06 |
| Floating `20` tag | Non-reproducible base | Week 06 |

If your own Dockerfile has these issues too, that is expected. The exercise asked for a working image.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `COPY server.js /app` without `WORKDIR` | `Cannot find module '/server.js'` | Set `WORKDIR` or use absolute paths consistently |
| `CMD npm start` (shell form) | `docker stop` takes 10 seconds | Exec form, or `CMD ["npm", "start"]` |
| Expecting `EXPOSE 3000` to publish | Connection refused | Add `-p 3000:3000` |
| Building from the wrong directory | `Dockerfile not found` or empty context | `cd` into the app folder first |
| `-p 3000:3000` twice | "port is already allocated" | Use a different host port |
| Forgetting `-t` | Image shows as `<none>:<none>` | Always tag |
