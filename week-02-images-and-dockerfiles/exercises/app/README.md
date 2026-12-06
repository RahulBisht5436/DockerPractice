# Starter application - Week 02

An Express API with **real dependencies**, so that `npm ci` is genuinely expensive and the build-cache
lesson is measurable rather than theoretical.

## What is here

| File | Purpose |
| --- | --- |
| `package.json` / `package-lock.json` | Real dependencies (express, pino, pino-http) and a dev dependency |
| `server.js` | The API, with graceful shutdown and build-metadata endpoints |
| `Dockerfile.naive` | Exercise 1 input: deliberately badly ordered |
| `Dockerfile.bad` | Exercise 5 input: at least eight distinct problems |
| `Dockerfile` | **You write this.** The correct version. |
| `.dockerignore` | **You write this** in exercise 2. |

## Endpoints

| Route | Response |
| --- | --- |
| `GET /` | `{"message":"week02 api","version":"<APP_VERSION>"}` |
| `GET /health` | `{"status":"ok"}` |
| `GET /info` | hostname, Node version, arch, `APP_VERSION`, `GIT_SHA`, environment, uptime |
| `POST /echo` | 201 with the JSON body echoed back |

## Configuration

| Variable | Default | Set by |
| --- | --- | --- |
| `PORT` | `3000` | run time |
| `BIND_HOST` | `0.0.0.0` | run time |
| `LOG_LEVEL` | `info` | run time |
| `NODE_ENV` | `development` | run time |
| `APP_VERSION` | `unset` | build time, via `ARG` promoted to `ENV` (exercise 4) |
| `GIT_SHA` | `unset` | build time, via `ARG` promoted to `ENV` (exercise 4) |

`/info` reporting `"appVersion": "unset"` means your `ARG` to `ENV` promotion is not wired up yet.

## Why there is a lockfile

`package-lock.json` is committed on purpose. It is what makes `npm ci` possible, and `npm ci` is what
makes the build deterministic. A Dockerfile that runs `npm install` without a lockfile can produce a
different dependency tree on every build, which defeats the point of shipping an immutable image.

## Testing it quickly

```bash
docker build -t week02-app:good .
docker run --rm -d --name w2 -p 3000:3000 week02-app:good
curl -s http://localhost:3000/health
curl -s http://localhost:3000/info
docker rm -f w2
```

## Hints

- Exercise 1 is about *ordering*. Compare your file against `Dockerfile.naive` line by line and ask
  "how often does the input to this instruction change?"
- `npm ci --omit=dev` skips `supertest`, which the runtime image does not need.
- Exercise 4 needs `ARG` re-declared after `FROM` to be usable inside the stage.
- Put `LABEL` instructions near the bottom. They are metadata, but they are still instructions, and a
  label containing a git SHA placed high in the file invalidates the cache on every commit.
