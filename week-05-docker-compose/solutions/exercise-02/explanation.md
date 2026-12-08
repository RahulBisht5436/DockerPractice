# Exercise 2 - Explanation

## Part A: the failure

```
starter, first up:
  api: exited (exit 1)
  db: running (exit 0)
  migrate: exited (exit 1)
  redis: running (exit 0)
  worker: exited (exit 1)
"code":"ECONNREFUSED","err":"connect ECONNREFUSED 172.23.0.2:5432","msg":"startup failed"
postgres 'ready to accept connections' lines: 2
starter, second up:
  api: running ... migrate: exited (exit 0) ... worker: running
```

**Root cause in one sentence**: bare `depends_on: [db]` only waits for the database **container to
start**, not for Postgres to accept connections; on a fresh volume Postgres spends a few seconds
initialising, so the API, worker and migrate each make a single connection attempt into that window and
exit, while on the second run the data directory already exists, Postgres is ready in well under a second,
and the race happens to be won.

That is why the bug is "intermittent". It depends on the volume's state, the machine's speed and the
image cache, which is exactly the kind of failure that passes on a developer's laptop and fails on a clean
CI runner.

### Two "ready" lines

On first start the Postgres entrypoint runs a **temporary server** to execute initialisation (creating the
user and database, running `/docker-entrypoint-initdb.d` scripts), shuts it down, then starts the real
server. Both log `database system is ready to accept connections`. Anything that waits for that log line,
or for "the port is open", can proceed during the temporary server and then lose its connection when it
shuts down.

## Part B: health-gated startup

```
fixed, first up (--wait returned after 13s; 15s in a second run):
  api: running  db: running  migrate: exited (exit 0)  redis: running  worker: running
POST /jobs -> 202
```

The changes:

- `healthcheck` on `db` and `redis`, so Compose has a definition of ready.
- `depends_on` with `condition: service_healthy` for the infrastructure, and
  `condition: service_completed_successfully` for `migrate`, which turns "run migrations before the app"
  into a declared dependency instead of a convention.
- `docker compose up -d --wait` returns only when every service is running and healthy, so scripts and CI
  can stop sleeping.

### Why `pg_isready -h 127.0.0.1`

The temporary init server listens on the Unix socket only. Polling a fresh container every 50 ms:

```
  0.00s socket=0 tcp=0
  0.60s socket=1 tcp=0     <- the temporary init server answers on the socket
  0.66s socket=0 tcp=0     <- and goes away
  0.84s socket=1 tcp=1     <- the real server
```

A socket-based healthcheck reported **ready** for a moment during initialisation. Here the window is
60 ms because the init is tiny; with real init scripts (a schema, seed data) it lasts as long as they run.
Checking over TCP tests what clients actually use.

## Part C: why Compose ordering is not enough

### A database outage while the API runs

```
GET /jobs across a db outage: 200x10 000x3 200x47
api restarts during the outage: 0
```

`000` means the 2-second client timeout expired: while `db` was stopped, its name did not resolve, and the
lookup hung (Week 04). The API did not restart: the `pg` pool discards broken connections and opens new
ones on the next query, so service came back by itself as soon as the database did. **No `depends_on`
setting is involved after startup.** Runtime resilience is the application's job.

### Startup with no ordering at all

```
DB_CONNECT_ATTEMPTS=1:  api restarts=3, state=running, /ready=200
DB_CONNECT_ATTEMPTS=15: api restarts=0, state=running, /ready=200    ("attempt":5,"of":15)
```

When the Docker daemon restarts, or the host reboots, containers with a restart policy are started by the
daemon, which knows nothing about `depends_on`. The API started 20 seconds before the database:

- With **one attempt**, the API crash-looped three times and only recovered because the restart policy
  kept restarting it. Without a restart policy it would have stayed dead. With a longer outage, Docker's
  increasing restart delay would keep it down for longer than the outage itself.
- With **retries**, it waited through five attempts, connected, and never restarted.

So the answer to "why both?":

| Mechanism | Covers | Does not cover |
| --- | --- | --- |
| `depends_on` + healthchecks | First start with `docker compose up` | Daemon restarts, reboots, dependency restarts later, other orchestrators |
| Application retry with backoff | Every start, on every platform | Outages after startup |
| Connection pool reconnect | Outages after startup | Nothing at startup |
| Restart policy | Crashes, as a backstop | Turns slow startups into crash loops and noisy logs |

Kubernetes, for example, has no `depends_on` at all. An application that retries its dependencies starts
correctly everywhere; Compose ordering just makes the common path fast and quiet.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Bare `depends_on` | Fails on fresh volumes or slow machines | `condition: service_healthy` |
| `sleep 10` in an entrypoint | Slow, and still races on a slow machine | Healthcheck plus retry |
| Socket-based `pg_isready` | Rare failures right after first init | `pg_isready -h 127.0.0.1` |
| A healthcheck on the app that checks the database | App marked unhealthy and restarted by an orchestrator during a database blip | Readiness for traffic, liveness for restarts (Week 07) |
| Relying on the restart policy instead of retrying | Crash loops and alert noise | Retry with backoff in the app |
