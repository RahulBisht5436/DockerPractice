# Starter application - Week 01

A deliberately tiny Node.js HTTP service. **There is no `Dockerfile` here. Writing it is exercise 3.**

## What it does

| Route | Response |
| --- | --- |
| `GET /` | `{"message": "<greeting>"}` |
| `GET /health` | `{"status": "ok"}` |
| `GET /info` | hostname, platform, architecture, Node version, PID, uptime, environment |
| anything else | 404 with a JSON error body |

## Configuration

All configuration is read from environment variables, which is how containerized applications should
be configured (https://12factor.net/config).

| Variable | Default | Purpose |
| --- | --- | --- |
| `PORT` | `3000` | Port the server listens on |
| `BIND_HOST` | `0.0.0.0` | Interface to bind to. Exercise 5 sets this to `127.0.0.1` on purpose. |
| `APP_GREETING` | `Hello from inside a container` | Text returned by `/` |
| `NODE_ENV` | `development` | Reported by `/info` |

## Why there are no dependencies

`package.json` has no `dependencies` on purpose. This week's goal is a working image, so the build
must not depend on the network or on a lockfile. Week 02 adds real dependencies and introduces
`npm ci`, lockfiles, layer ordering and build cache.

## Running it without Docker (optional)

If you happen to have Node 20+ installed:

```bash
node server.js
```

You do not need to. The point of exercise 3 is that the container supplies the runtime.

## Hints for exercise 3

- The base image you want is `node:20-alpine`.
- Think about the order of instructions: `WORKDIR` before `COPY`, `COPY` before `CMD`.
- `EXPOSE` documents the port. It does not publish it; `-p` at run time does that.
- Use the exec form for `CMD`, i.e. `CMD ["node", "server.js"]`, not `CMD node server.js`. Week 02
  explains why this matters for signal handling, but build the good habit now.
- Build from inside this directory: `docker build -t week01-app:1.0 .`
