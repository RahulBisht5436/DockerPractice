# Week 05 Concepts - Docker Compose

## The plain-English version

Think of Weeks 03 and 04 as building a restaurant kitchen by hand: you bought each appliance, plumbed
each pipe and labelled each shelf yourself, in the right order, from memory.

- A **Compose file** is the floor plan. It says what goes where and what connects to what, and anyone can
  build the same kitchen from it.
- A **service** is a station on the plan (the grill, the fridge). **Scaling** puts three identical grills
  where the plan has one.
- A **project** is one kitchen built from the plan. Two copies of the plan in two folders with the same
  name build into the same kitchen, which is why projects need explicit names.
- **`depends_on`** is the order the stations are switched on. A **healthcheck** is the light that says
  the oven is actually hot, not just plugged in. The cooks (the application) should still check the oven
  themselves, because after a power cut the stations come back on in whatever order the building
  manager (the Docker daemon) chooses.
- **`docker compose down -v`** demolishes the kitchen including the walk-in freezer and everything in it.

```mermaid
graph LR
    subgraph project["project week05-ops"]
        P["proxy<br/>127.0.0.1:18500"] --> A1["api-1"]
        P --> A2["api-2"]
        A1 --> DB[("db<br/>volume pgdata")]
        A2 --> DB
        A1 --> R[("redis")]
        A2 --> R
        W["worker x3"] --> R
        W --> DB
        M["migrate<br/>(runs once)"] --> DB
    end
    F["compose.yaml"] -. "docker compose up" .-> project
```

## 1. What Compose is, and what it is not

Docker Compose is a client that reads a YAML description of an application (services, networks,
volumes, configuration) and makes the Docker Engine match it. Everything it creates is an ordinary
container, network or volume. You can inspect them with the commands from Weeks 01 to 04, because that
is all they are.

Three consequences follow:

- **Compose adds no runtime.** Nothing of Compose runs while your stack runs. Restart policies are
  enforced by the Docker daemon; DNS is the embedded resolver from Week 04; healthchecks are run by the
  daemon. When the host reboots, Compose is not involved in bringing anything back.
- **Compose is declarative, per command.** `docker compose up` compares what exists (found by labels)
  with what the file describes, and creates, recreates or leaves alone each container. It is not a
  controller watching your stack continuously, the way Kubernetes is.
- **Compose is single-host.** It schedules onto one Docker Engine. It has no concept of nodes, no
  rolling updates across machines, and no self-healing beyond the daemon's restart policies.

Compose is the right tool for development environments, CI test stacks, demos, and small single-host
deployments. Section 13 covers where its limits start.

## 2. The project model

Everything Compose creates belongs to a **project**. The project name prefixes every resource:

| Resource | Name | Example |
| --- | --- | --- |
| Container | `<project>-<service>-<n>` | `week05-ops-api-2` |
| Network | `<project>_<network>` | `week05-ops_back` |
| Volume | `<project>_<volume>` | `week05-ops_pgdata` |

The project name comes from, in order: `-p`, the `COMPOSE_PROJECT_NAME` variable, the top-level `name:`
key, and finally the name of the directory containing the file. **Set `name:` explicitly.** Directory-
derived names change when someone clones into a different folder, and two checkouts with the same folder
name will share, and overwrite, each other's containers and volumes.

Compose finds its resources by labels, not by names:

```
com.docker.compose.project=week05-translate
com.docker.compose.service=api
com.docker.compose.container-number=1
com.docker.compose.config-hash=bc45f9f6...
```

`config-hash` is a hash of the service's resolved configuration. On `up`, a container whose hash still
matches is left running; one whose hash changed is recreated. That is why editing one service in a large
file restarts only that service.

On every network a service joins, Compose adds the **service name** as a DNS alias. `api` resolves to
every running `api` container on networks the caller shares, exactly like `--network-alias` in Week 04.

## 3. Anatomy of a Compose file

```yaml
name: week05-ops                      # the project name

x-app: &app                           # an extension field: ignored by Compose, reusable via anchors
  image: week05-jobs:1.0
  restart: unless-stopped

services:
  api:
    <<: *app                          # YAML merge: copy every key from x-app
    command: ["node", "src/api.js"]
    networks: [front, back]
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1:3000/ready"]
      interval: 5s
    depends_on:
      migrate: { condition: service_completed_successfully }

networks:
  front: {}
  back: { internal: true }

volumes:
  pgdata: {}
```

- **`services`** become containers. **`networks`** and **`volumes`** declare named resources; a service
  that lists no networks joins `<project>_default`.
- **The filename** should be `compose.yaml`. `docker-compose.yml` still works, and the old top-level
  `version:` key is obsolete and ignored: delete it.
- **`x-` extension fields** plus YAML anchors (`&name`, `*name`, `<<:`) are how you avoid copy-pasting
  shared configuration. `<<:` merges maps only, one level deep: a service that sets its own
  `environment:` replaces the anchored one entirely instead of merging. Exercise 5's file uses two anchors,
  one for the service and one for its environment, for that reason.
- **The Compose Specification** is the current format. The documentation's "Compose file reference" is
  the authority on which keys exist.

## 4. `build` and `image` together

```yaml
api:
  build: ./app
  image: week05-jobs:1.0
  pull_policy: build
```

With both keys, Compose builds from `./app` and tags the result `week05-jobs:1.0`. Other services can
then use `image: week05-jobs:1.0` without building again. Building one image and running it as several
services (API, worker, migration) is the normal pattern: one artefact, several roles.

`pull_policy: build` tells Compose to always build this image and never try to pull it. Without it,
`docker compose up` tries to pull `week05-jobs:1.0` from Docker Hub first, prints `pull access denied`,
and then builds anyway. It is noise, and a real risk: if someone publishes an image with that name,
Compose pulls it.

## 5. Startup ordering: the problem

```yaml
api:
  depends_on: [db]
```

This waits until the `db` **container has started**, which takes milliseconds. Postgres needs seconds to
initialise a new data directory. On a fresh volume the API's first connection attempt arrives in that
window and is refused:

```
"code":"ECONNREFUSED","err":"connect ECONNREFUSED 172.23.0.2:5432","msg":"startup failed"
```

The second `docker compose up` works because the data directory now exists and Postgres starts in well
under a second. So the bug appears exactly where it hurts most (a new developer, a clean CI runner) and
disappears when you try to reproduce it.

**Postgres's double start.** On first initialisation, the image's entrypoint starts a temporary server,
runs initialisation, stops it, and starts the real server. Both print `database system is ready to accept
connections`. The temporary server listens **only on the Unix socket**. Measured in exercise 2:

```
  0.60s socket=1 tcp=0     <- temporary init server
  0.66s socket=0 tcp=0
  0.84s socket=1 tcp=1     <- real server
```

So "wait for the log line" and "socket `pg_isready`" can both say ready while clients cannot connect.

## 6. Startup ordering: the fix, and its limits

```yaml
db:
  healthcheck:
    test: ["CMD", "pg_isready", "-h", "127.0.0.1", "-U", "jobs", "-d", "jobs"]
    interval: 2s
    timeout: 3s
    retries: 30
    start_period: 30s
api:
  depends_on:
    db:      { condition: service_healthy }
    migrate: { condition: service_completed_successfully }
```

| Condition | Waits until |
| --- | --- |
| `service_started` (the bare list) | The container has started |
| `service_healthy` | The container's healthcheck reports `healthy` |
| `service_completed_successfully` | The container has exited with code 0 (migrations, seed jobs) |

**Healthcheck timing**: `interval` is the time between checks, `timeout` the limit for one check, and
`retries` the number of consecutive failures before `unhealthy`. During `start_period`, failures do not
count, but a success marks the container healthy immediately, so a generous `start_period` costs nothing
on a fast start. `start_interval` (Engine 25 or newer) sets a faster check rate during the start period.

**`docker compose up --wait`** returns only once every service is running and healthy (or completed), and
fails if one is not. Use it in scripts and CI instead of `sleep`.

**The limits.** `depends_on` is applied by Compose, only when Compose starts the stack. It does nothing
when:

- the Docker daemon restarts, or the host reboots, and restart policies bring containers back in no
  particular order;
- a dependency restarts or fails after startup;
- the same image runs under another orchestrator (Kubernetes has no `depends_on`).

Exercise 2 started the API 20 seconds before its database. With one connection attempt it crash-looped
three times; with retries it waited and never restarted. **Applications must retry their dependencies
at startup, with a bound and a delay, and reconnect at runtime.** Compose's ordering makes the common
path fast and quiet; it is not what makes the system correct.

## 7. Configuration: two mechanisms that look alike

**Interpolation** fills `${...}` in the Compose file, before anything runs:

| Syntax | Meaning |
| --- | --- |
| `${VAR}` | The value, or an empty string with a warning |
| `${VAR:-default}` | `default` if `VAR` is unset **or empty** |
| `${VAR-default}` | `default` only if `VAR` is unset |
| `${VAR:?message}` | Fail with `message` if unset or empty |
| `$$` | A literal `$`, for example in a shell `command:` |

Values come from, highest first: the shell environment, then the `.env` file in the project directory
(or `--env-file`), then the defaults in the file.

**Container environment variables** are what the process sees, highest first:

1. `docker compose run -e VAR=value`
2. `environment:`
3. `env_file:`
4. `ENV` in the image

The confusion is the names. **`.env` is input to interpolation and never reaches a container by itself.**
**`env_file:` loads variables directly into one service's container and is not used for interpolation.**
Exercise 3 measured both: a variable set only in `.env` was absent in the container.

Always check the result rather than reasoning about it:

```bash
docker compose config                 # the fully resolved model, after interpolation and merging
docker compose config --environment   # the variables used for interpolation
docker compose exec api env           # what the process actually got
```

**Secrets.** `docker compose config` prints interpolated secrets in plain text, and `docker inspect`
shows every environment variable. Environment variables are fine for practice passwords and non-secret
configuration; real secrets belong in files (`secrets:`, Week 07). Use `${VAR:?message}` for every secret,
so a missing value fails loudly instead of interpolating as an empty password.

## 8. Layering files: override, merge, include

**Automatic override.** With no `-f`, Compose loads `compose.yaml` and, if present,
`compose.override.yaml`. That is the conventional place for development-only settings (debug logging,
published ports, mounted source).

**Explicit files.** `docker compose -f compose.yaml -f compose.ci.yaml up` loads exactly those files, in
order. **Any `-f` disables the automatic override**: this is the standard way to keep development
settings out of CI.

**Merge rules**, for each later file:

| Kind of key | Behaviour | Examples |
| --- | --- | --- |
| Single values | Replaced | `image`, `command`, `restart` |
| Maps | Merged by key | `environment`, `labels`, `healthcheck` |
| Most sequences | Appended (some deduplicated) | `ports`, `expose`, `dns` |
| `volumes`, `devices` | Merged by container path | `volumes` |

Because sequences append, an override cannot normally remove an entry. Two YAML tags fix that:

```yaml
services:
  api:
    ports: !reset []            # remove every port the base file declared
    volumes: !override          # replace the list instead of merging it
      - ./other.conf:/etc/app.conf:ro
```

**`include:`** (Compose 2.20 or newer) imports another Compose file as a separate sub-project with its own
relative paths, which is the clean way to compose stacks owned by different teams. **`extends:`** copies
one service's definition into another. Prefer anchors within a file, and `include` across files.

## 9. Profiles

```yaml
shell:
  image: nicolaka/netshoot:v0.14
  profiles: [tools]
```

A service with `profiles:` exists only when one of its profiles is active (`--profile tools`, or
`COMPOSE_PROFILES=tools`). Services with no `profiles:` are always active. Use profiles for debugging
tools, admin interfaces, load generators and seed jobs: they are documented in the same file and never
start by accident. Running a profiled service by name (`docker compose run --rm shell`) activates it for
that command.

## 10. The development loop

Three ways to get a code change into a running container, measured in exercise 4 on Docker Desktop with
the project on the Windows filesystem:

| Loop | Save to served | How |
| --- | --- | --- |
| Rebuild | 6.2 s | `docker compose up -d --build --wait api` |
| Bind mount + `node --watch` | **Never** | `volumes: - ./src:/app/src` |
| `develop.watch` sync + `node --watch` | 1.2 s | `docker compose up --watch` |

**Why the bind mount fails.** File-watching tools in the container rely on inotify events. Edits on the
Windows or macOS side of a Docker Desktop bind mount update the file but do not produce inotify events
inside the Linux VM (Week 03, exercise 3). On a Linux host, or with the project in the WSL 2 filesystem,
bind mounts reload in about a second.

**`develop.watch`** watches files on the host with the host's own APIs and copies changes into the
container through the Docker API. The write happens inside the VM, so the container's watcher fires:

```yaml
api:
  command: ["node", "--watch", "src/api.js"]
  develop:
    watch:
      - action: sync              # copy; the app reloads itself
        path: ./src
        target: /app/src
      - action: rebuild           # build a new image and recreate the container
        path: ./package-lock.json
      - action: sync+restart      # copy, then restart the container (config read at startup)
        path: ./config
        target: /app/config
```

Dependencies must use `rebuild`, because `npm ci` runs at build time. Never sync `node_modules`: it is
large, and its native modules are compiled for the host instead of the container.

## 11. Scaling

```bash
docker compose up -d --scale worker=3
```

Compose creates replicas `worker-1` to `worker-3`, all sharing the service's DNS name. Whether that helps
depends on how work reaches them:

- **Pull** (workers taking jobs from a queue) balances itself. Exercise 5: 30 jobs in 6.9 s with one
  worker, 2.5 s with three, 10 each.
- **Push** (a proxy sending requests to `api`) depends on the proxy noticing the replicas.

**The proxy problem.** nginx resolves `server api:3000;` once, when it loads its configuration. Replicas
added later get **no traffic** until the proxy reloads (exercise 5: 30 of 30 requests to the original
replica). Even after a reload, each nginx worker process keeps its own round-robin position, so a low
request count looks badly skewed (23/4/3).

The fix re-resolves the name and shares state between workers:

```nginx
resolver 127.0.0.11 valid=5s ipv6=off;
upstream api {
    zone api 64k;
    server api:3000 resolve;      # nginx 1.27.3 or newer
}
```

That measured 30/30/30, with no errors when scaling back down. Other proxies, such as Traefik, discover
containers from Docker labels instead of DNS.

**What cannot scale**: any service with a fixed published port. `--scale proxy=2` fails with
`Bind for 127.0.0.1:18500 failed`, because two containers cannot listen on one host port. Put one thing
on the host port and scale what is behind it. Likewise, do not set `container_name:` on a service you
might scale; a fixed name allows only one container.

## 12. Operating a stack

| Task | Command | Notes |
| --- | --- | --- |
| Start or update | `docker compose up -d --wait` | Recreates only services whose configuration changed |
| Status | `docker compose ps` | `-a` includes exited one-off and init containers |
| Logs | `docker compose logs -f --tail 50 api` | `--since 5m`, `--no-log-prefix` |
| Shell in a running container | `docker compose exec api sh` | Runs as the container's user |
| One-off task | `docker compose run --rm migrate` | New container, same networks and environment |
| Restart | `docker compose restart api` | Does **not** apply configuration changes; use `up -d` |
| Stop, keep containers | `docker compose stop` | `start` resumes |
| Remove containers and networks | `docker compose down` | Named volumes **kept** |
| Remove everything, including data | `docker compose down -v` | Deletes the project's named volumes |

**Graceful stop.** `stop` and `down` send `SIGTERM`, wait `stop_grace_period` (10 seconds by default),
then send `SIGKILL`. Exercise 5's API and worker both exit with code 0 in under 2 seconds because they
handle `SIGTERM`. An exit code of 137 means the process was killed: it ignored the signal, or it is
running under a shell that does not forward it (Week 02).

**`down -v` destroys data.** It deletes every named volume in the project, which means your database. Use
plain `down` routinely, and make any reset command explicit, named, and documented as destructive.

**`restart` versus `up`.** `docker compose restart` restarts the existing container with its old
configuration. After editing the file, run `docker compose up -d`, which recreates the containers whose
`config-hash` changed.

## 13. Compose in production: where it fits

Compose on a single host is a legitimate deployment for small internal tools and low-traffic services,
if you accept its limits and close the obvious gaps:

- **Pin images** by version (and ideally by digest); never deploy `latest`.
- **Restart policies** on every long-running service, and healthchecks that test something meaningful.
- **No source bind mounts**, no `develop:` sections, no debug overrides: use an explicit
  `-f compose.yaml -f compose.prod.yaml`.
- **Secrets as files** (Week 07), not environment variables.
- **Resource limits** (`mem_limit`, `cpus`, `pids_limit`) so one service cannot starve the host.
- **Log rotation** (`logging: options: max-size`), because the default `json-file` driver grows without
  bound.
- **Publish only the proxy**, bound to the interface that should receive traffic.
- **Backups** of every named volume that holds data (Week 03).

What it cannot give you: more than one host, rolling updates without downtime, automatic rescheduling
when the host dies, or a controller that continuously corrects drift. When you need those, that is the
point to move to Kubernetes or a managed container platform. The Compose file still documents the
architecture you are moving.

## 14. Summary

| Concept | One line |
| --- | --- |
| Project | A name that prefixes and labels everything Compose creates; set it with `name:` |
| Service name | The DNS name on every network the service joins |
| `depends_on` bare | Waits for the container to start: almost never what you mean |
| `service_healthy` | Waits for the healthcheck; make the healthcheck test what clients use |
| App retries | Required anyway: daemon restarts and other orchestrators ignore `depends_on` |
| `.env` | Interpolation input only |
| `env_file:` | Container variables only |
| `compose.override.yaml` | Automatic, unless any `-f` is given |
| `!reset` / `!override` | Remove or replace merged lists |
| Profiles | Services that exist only when asked for |
| `develop.watch` | Host-side watching plus sync; works where bind-mount watching does not |
| Scaling | Pull-based workers scale freely; push needs a proxy that re-resolves |
| `down -v` | Deletes your data |
