# week05-jobs

A small job-queue application used for every Compose exercise this week. One image, three roles:

| Role | Command | What it does |
| --- | --- | --- |
| `api` | `node src/api.js` (default) | HTTP API: accepts jobs, stores them in Postgres, pushes their IDs onto a Redis list |
| `worker` | `node src/worker.js` | Pops job IDs from Redis, processes them, writes results back to Postgres |
| `migrate` | `node src/migrate.js` | Creates the schema (idempotent), then exits |

```text
client --> api --INSERT--> postgres
            |                 ^
            +--RPUSH--> redis |
                          |   |
                 worker <-BLPOP
                    +--UPDATE-+
```

```bash
docker build -t week05-jobs:1.0 .
```

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `PGHOST`, `PGUSER`, `PGPASSWORD`, `PGDATABASE` | none | Standard Postgres variables, read by the `pg` library |
| `REDIS_URL` | `redis://redis:6379` | Redis connection |
| `PORT` / `BIND_HOST` | `3000` / `0.0.0.0` | API listen address |
| `SERVICE_NAME` | `api` | Name in logs |
| `APP_ENV`, `GREETING`, `LOG_LEVEL` | `development`, `hello`, `info` | Reported by `/info`; exercise 3 uses them to test precedence |
| `DB_CONNECT_ATTEMPTS` | `1` | How many times to try the first database connection before exiting |
| `DB_CONNECT_DELAY_MS` | `1000` | Delay between those attempts |
| `QUEUE_NAME` | `jobs` | Redis list name |
| `WORK_MS` | `200` | Simulated processing time per job (worker) |

`DB_CONNECT_ATTEMPTS=1` is deliberate: it is the "fail fast and let the platform restart me" choice, and
exercise 2 is about what that costs.

## Endpoints

| Endpoint | Returns |
| --- | --- |
| `GET /` | `message` (from `src/message.js`, edited in exercise 4), `greeting`, and `servedBy` (the container's hostname) |
| `GET /health` | Liveness: `200` whenever the process is serving |
| `GET /ready` | Readiness: `200` only if Postgres and Redis both answer within 1.5 s, else `503` with details |
| `GET /info` | Effective configuration. The password is reported only as `pgPasswordSet: true` |
| `POST /jobs` | `{"text": "..."}` (1 to 500 characters) -> `202` with the job ID |
| `GET /jobs?limit=20` | Recent jobs and counts by status |
| `GET /jobs/:id` | One job |

`node src/print-config.js` prints the effective configuration without connecting to anything
(exercise 3).

## Design notes

- **Parameterised SQL everywhere**, a 4 KB request body limit, and input validation, so the API is safe
  to point real traffic at.
- **Liveness and readiness are different endpoints.** A database outage makes the API not ready, which
  is what a healthcheck or load balancer should act on, without making it "dead". Week 07 returns to
  this distinction.
- **Errors**: details are logged; clients get a stable `internal error` message, never a stack trace or
  SQL text.
- **Delivery is at-most-once.** If a worker dies between popping an ID and finishing the job, the row
  stays in `processing`. That is acceptable for an exercise and named honestly in the code; a production
  queue would use `BLMOVE` into a processing list, or a database-backed queue with `SKIP LOCKED`.
- **Graceful shutdown**: on `SIGTERM` the API stops accepting connections and closes its pools; the worker
  finishes its current job and exits within about 2 seconds.
- **Runs as `node`** (UID 1000).
