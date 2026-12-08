# node-app - the Week 02 API, carried forward

The same Express API you containerised in Week 02, with two changes so that a `test` build target has
something real to run:

- `server.js` exports the app and only opens a port when run directly (`require.main === module`).
- `test/server.test.js` holds four tests, using `supertest` (a devDependency) and the built-in
  `node --test` runner. Run them with `npm test`.

`Dockerfile` is Week 02's final, fixed Dockerfile with its comments trimmed. It is the **before**
picture for exercise 1: do not edit it.

| Endpoint | Returns |
| --- | --- |
| `GET /` | `{ message, version }` |
| `GET /health` | `{ status: "ok" }` |
| `GET /info` | Hostname, Node version, architecture, app version, git SHA, environment, uptime |
| `POST /echo` | The JSON body you sent, with status 201 |

| Variable | Default | Meaning |
| --- | --- | --- |
| `PORT` | `3000` | Listen port |
| `BIND_HOST` | `0.0.0.0` | Listen address |
| `LOG_LEVEL` | `info` | pino log level |
| `APP_VERSION`, `GIT_SHA` | `unset` | Set from build arguments |

Dependencies: `express`, `pino` and `pino-http` at runtime (`npm ci --omit=dev` reports 83 packages,
82 top-level entries in `node_modules`), plus `supertest` for tests (100 top-level entries with
devDependencies installed).
