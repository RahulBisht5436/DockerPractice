# Week 05 Interview Questions - Docker Compose

---

## Level 1 - Junior and mid-level

### Q1. What is Docker Compose, and what does it actually create?

**Short answer**: A client that reads a YAML description of a multi-container application and makes the
Docker Engine match it. It creates ordinary containers, networks and volumes.

**Deeper explanation**: Nothing of Compose runs while the stack runs. Restart policies, healthchecks and
DNS are all the daemon's. Compose groups resources into a **project** and finds them again by labels such
as `com.docker.compose.project`. That makes it single-host and per-command: it reconciles when you run
`up`, not continuously.

**Follow-ups**: "What happens to a Compose stack when the host reboots?" (The daemon restarts containers
that have a restart policy, without Compose and without `depends_on` ordering.)

---

### Q2. How do services in a Compose file find each other?

**Short answer**: By service name. Compose puts the services on user-defined networks and registers each
service name as a DNS alias with Docker's embedded DNS server.

**Deeper explanation**: `api` resolves to every running `api` container on networks the caller shares.
Services that list no networks join `<project>_default`. Services on different networks cannot resolve
each other, which is how you segment tiers. Containers talk to each other on the **container** port; the
`ports:` mapping only matters for traffic from the host.

---

### Q3. What does `depends_on` do?

**Short answer**: In its bare list form, it only orders container **start**: `db` is started before `api`.
It does not wait for the database to be ready.

**Deeper explanation**: Use the long form with `condition: service_healthy` (and a healthcheck on the
dependency), or `condition: service_completed_successfully` for one-shot jobs such as migrations. Even
then, it only applies when Compose starts the stack, so the application should still retry.

**Follow-ups**: "Why does the bug only appear the first time?" (Postgres initialises a new data directory
on first start, which takes seconds; later starts take well under a second.)

---

### Q4. What is the difference between `docker compose down` and `docker compose down -v`?

**Short answer**: `down` removes containers and networks and keeps named volumes. `down -v` also deletes
the project's named volumes, which means the data.

**Deeper explanation**: Bind-mounted host directories are never deleted by either. External volumes
(`external: true`) are not deleted either. Treat `down -v` as a destructive reset, never the routine way to
stop.

---

### Q5. What is the `.env` file for?

**Short answer**: Values for **interpolation**, the `${VAR}` substitutions inside the Compose file. It is
not passed to containers.

**Deeper explanation**: A variable defined only in `.env` reaches a container only if the file references
it, for example `environment: LOG_LEVEL: ${LOG_LEVEL}`. To load a file of variables straight into a
container, use `env_file:`. Shell variables beat `.env`. Commit `.env.example`, never `.env`.

---

### Q6. What is the difference between `docker compose exec` and `docker compose run`?

**Short answer**: `exec` runs a command inside an **existing** running container. `run` creates a **new**
container from the service's definition, with its networks, volumes and environment.

**Deeper explanation**: `exec` is for inspecting a live service. `run` is for one-off tasks: migrations,
admin scripts, a shell with the app's configuration. Use `run --rm` so the one-off container is deleted
afterwards. `run` does not publish the service's ports unless you pass `--service-ports`.

---

### Q7. How do you see the configuration Compose will actually use?

**Short answer**: `docker compose config`.

**Deeper explanation**: It prints the fully resolved model after interpolation, merging of every file,
and profile selection. It is the fastest way to debug "my override did not apply" or "where does this value
come from". Add `-q` to validate only. Beware: it prints interpolated secrets in plain text.

---

## Level 2 - Mid to senior

### Q8. Your stack works on your laptop but fails on the first CI run with connection refused errors. What is happening, and how do you fix it properly?

**Short answer**: A startup race. CI starts with fresh volumes, the database takes seconds to initialise,
and the application's single connection attempt arrives before it is ready. Fix it in two layers:
healthcheck-gated `depends_on`, and retries in the application.

**Deeper explanation**: Healthchecks plus `condition: service_healthy` and `docker compose up --wait`
make the CI start deterministic. The healthcheck must test what clients use: Postgres's temporary init
server answers on the Unix socket only, so `pg_isready` must use `-h 127.0.0.1`. Application retries, with
a bound and a delay, cover everything Compose does not control: daemon restarts, dependency restarts, and
other orchestrators.

**Follow-ups**: "Why not `sleep 15`?" (It is slow on fast machines and still races on slow ones.) "Why not
just a restart policy?" (It turns a slow start into a crash loop with noisy logs and growing restart
delays.)

---

### Q9. A colleague added `ports: []` to `compose.ci.yaml` to stop publishing ports in CI. The ports are still published. Why?

**Short answer**: When files are merged, sequences such as `ports` are appended, so an empty list adds
nothing. Use `ports: !reset []`.

**Deeper explanation**: Single values are replaced, maps are merged by key, and most lists are appended.
`!reset` clears the inherited value, and `!override` replaces it wholesale. Check the result with
`docker compose -f compose.yaml -f compose.ci.yaml config`. Also check that CI does not load
`compose.override.yaml`: it is automatic only when no `-f` is given.

---

### Q10. An environment variable has the wrong value inside a container. How do you find where it came from?

**Short answer**: Work down the precedence list and verify each layer with output, not by reading files.

**Deeper explanation**: For the container: `run -e`, then `environment:`, then `env_file:`, then image
`ENV`. If the value is in `environment:` as `${VAR}`, the interpolation order applies: shell, then `.env`,
then `:-default`. Commands: `docker compose exec svc env` (what it got), `docker compose config` (what
Compose resolved), `docker compose config --environment` (interpolation inputs), `env | grep VAR` in your
shell (a stale exported variable is the classic cause), and `docker image inspect` for image `ENV`.

---

### Q11. You scaled the API to three replicas behind nginx. All traffic still goes to one. Why, and how do you fix it?

**Short answer**: nginx resolved `api` once, when it loaded its configuration, and only knows the
original replica. Reload nginx after scaling, or configure it to re-resolve.

**Deeper explanation**: The re-resolving configuration is a `resolver 127.0.0.11 valid=5s;` directive
plus `server api:3000 resolve;` in an upstream with a shared `zone` (open-source nginx 1.27.3 or newer).
The zone also makes all nginx worker processes share one round-robin rotation; without it, each worker
starts at the first server, and low traffic looks skewed. Alternatives are proxies that discover backends
from Docker labels, such as Traefik. Note that the proxy itself cannot be scaled while it publishes a
fixed host port.

---

### Q12. What is the fastest reliable development loop with Compose on Docker Desktop, and why does the obvious approach fail?

**Short answer**: `develop.watch` with `sync` for source and `rebuild` for dependency files, combined
with a watcher in the container such as `node --watch`. The obvious approach, a bind mount plus a watcher,
often never reloads.

**Deeper explanation**: On Docker Desktop with the project on the Windows or macOS filesystem, changes
through the bind mount do not produce inotify events inside the Linux VM. `develop.watch` watches on the
host and copies files into the container through the Docker API, so the event happens inside the VM.
Measured: about 1.2 seconds, versus 6 seconds for a rebuild and no reload at all for the bind mount.
Dependency changes still need `rebuild`, because they are installed at build time.

---

### Q13. How do you handle secrets in a Compose project?

**Short answer**: Not in the Compose file and not in git. For development, `.env` (git-ignored) with
`${VAR:?message}` so missing values fail loudly. For anything real, Compose `secrets:` mounted as files.

**Deeper explanation**: Environment variables are visible in `docker compose config`, `docker inspect`,
`/proc/<pid>/environ`, child processes, and crash dumps or debug endpoints. Secrets as files under
`/run/secrets/` avoid most of that, and the application reads them (many images support a `*_FILE`
variable convention). Build-time secrets use BuildKit secret mounts, never `ARG` (Week 06 and Week 07).

---

## Level 3 - Senior and staff

### Q14. Would you run production on Docker Compose? Make the case for and against.

**Short answer**: For a small, single-host service with tolerable downtime during deploys, yes, with
discipline. For anything needing high availability, zero-downtime deploys or multiple hosts, no.

**Deeper explanation**: In favour: one artefact describes the system, it is simple to operate, and
there is nothing extra to run. Required discipline: pinned image versions, restart policies, meaningful
healthchecks, resource limits, log rotation, secrets as files, only the proxy published, explicit
`-f` files with no development overrides, and tested volume backups. Against: no rescheduling when the
host dies, no rolling updates (`up -d` recreates containers, so there is a gap), no controller correcting
drift, and no multi-host networking. The point to move is when an outage of the single host, or a deploy
gap, becomes unacceptable, which is a business decision as much as a technical one.

---

### Q15. Design the Compose setup for a team of 20 developers, CI and a staging host, sharing one application.

**Short answer**: One base `compose.yaml` that is the production-shaped truth, plus small, explicit
layers for each environment, all validated in CI.

**Deeper explanation**:

- **Base file**: services, networks, healthchecks, depends_on conditions, no published ports except the
  proxy, no secrets, `name:` set, images pinned.
- **Development**: `compose.override.yaml` (loaded automatically) with `develop.watch`, debug logging,
  published ports bound to `127.0.0.1`, and a `tools` profile for admin interfaces.
- **CI**: `-f compose.yaml -f compose.ci.yaml`, with `!reset` on ports, `up --wait`, and `down -v` in a
  cleanup step, using a unique project name per job (`-p ci-$JOB_ID`) so parallel jobs never collide.
- **Staging**: `-f compose.yaml -f compose.staging.yaml`, images by digest built once by CI, secrets as
  files from the host's secret store.
- **Guardrails**: `docker compose config -q` for every file combination in CI; a lint rule against
  secrets in `environment:`; `.env` in `.gitignore`, with a committed `.env.example`; `include:` for
  stacks owned by other teams rather than copy-pasting their services.

---

### Q16. A worker service processes jobs from a Redis list. During a deploy, some jobs disappear. Explain the likely cause and the design fix.

**Short answer**: The worker pops a job (removing it from Redis) and is then stopped or killed before
finishing. With pop-then-process, delivery is at-most-once.

**Deeper explanation**: Two separate fixes. First, **shutdown**: handle `SIGTERM`, stop taking new jobs,
finish the current one, and set `stop_grace_period` longer than the longest job; check that the exit code
is 0, not 137. Second, **delivery semantics**: for at-least-once delivery, move the job atomically to a
processing list (`BLMOVE`) or use Redis Streams with consumer groups and acknowledgements, and reclaim
unacknowledged jobs after a timeout. At-least-once means jobs can run twice, so the handler must be
idempotent; this course's worker guards with `UPDATE ... WHERE status = 'queued'`. The underlying
principle: any consumer can die at any instruction, so design for that, not for clean shutdowns only.

---

### Q17. Your team's Compose file has grown to 600 lines across 25 services, and changes keep breaking unrelated services. How do you fix it?

**Short answer**: Split ownership with `include:`, remove duplication with extension fields, and make the
merged result testable.

**Deeper explanation**: `include:` lets each team own a Compose file with its own relative paths while the
top-level file assembles them. `x-` fields with anchors capture the shared conventions (logging, restart
policy, labels) once. Profiles keep optional services out of the default start. In CI, render
`docker compose config` for each supported combination and diff it against the previous commit, so a
review shows the effective change, not just the text change. And question the premise: 25 services for one
developer's laptop often means developers should run only their own service plus dependencies, with the
rest stubbed or shared.
