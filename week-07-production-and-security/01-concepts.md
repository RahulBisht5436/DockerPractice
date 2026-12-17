# Week 07 Concepts - Production Readiness and Security

## 1. The plain-English version

Think of a container as a room you have lent to a contractor.

- **The user** decides whose name is on the badge. Most containers hand out the master key by
  default, because the default user is root.
- **Capabilities** are the individual powers on that badge: change any file's owner, open a raw
  network socket, create a device. Root's badge has about fourteen of them. Almost every application
  needs none.
- **A read-only root filesystem** means the walls cannot be redecorated. The contractor gets a few
  labelled trays (`tmpfs`) to put things in, and everything else is fixed.
- **Limits** are how much electricity, water and floor space the room has. Without them, one
  contractor can take the whole building down.
- **A health check** is you knocking on the door and asking "is the work going?" rather than looking
  at the car outside and concluding someone is in.
- **A restart policy** is what you do when nobody answers: let them back in, and how quickly.
- **Graceful shutdown** is giving notice before changing the locks, so the work in progress gets
  finished instead of abandoned.
- **Secrets** are the keys to other rooms. Taped to the door (`environment:`) everyone passing can
  read them; handed over as a sealed envelope (a file) only the person inside can.
- **Scanning** is reading the manifest of materials. It tells you what you brought in, not whether
  anybody can reach it.

```mermaid
graph TB
    subgraph host["the host"]
        D["Docker daemon<br/>runs as root"]
        S[("/var/run/docker.sock<br/>= root on the host")]
        S --- D
    end
    subgraph container["one container"]
        P["PID 1<br/>UID 1000, CapEff 0<br/>NoNewPrivs 1"]
        RO["/ read-only"]
        T["tmpfs /tmp<br/>noexec nosuid nodev"]
        L["memory 128M · cpus 2.0 · pids 64"]
        H["HEALTHCHECK<br/>/health vs /ready"]
        SEC["/run/secrets/db_password<br/>read-only bind mount"]
    end
    D -->|creates| container
    P --- RO
    P --- T
    P --- SEC
    L -.->|cgroup v2| P
    H -.->|reports, does not act| D
```

Each of the controls in that container is a separate decision with a separate failure mode. The point
of this week is that they are not interchangeable, and that "we hardened it" is not a statement you
can check.

## 2. Who the process is: users, UIDs and `USER`

A container has no user database of its own that the kernel cares about. **The kernel sees a UID**, a
number. `USER node` in a Dockerfile resolves `node` through the *image's* `/etc/passwd` at build time
and stores the result; the running process is UID 1000, and the name only matters to programs inside
that read `/etc/passwd` themselves.

```dockerfile
USER node                 # resolved via the image's /etc/passwd
```

```yaml
services:
  db:
    user: "70:70"         # numeric is unambiguous and needs no passwd entry
```

Three consequences that catch people out:

- **UIDs are shared with the host.** UID 1000 inside is UID 1000 outside, unless user namespaces are
  on (section 5). A file written to a bind mount is owned by that host UID, which is why Week 03's
  permission errors happened.
- **`user:` in Compose overrides `USER` in the image** and does not consult the image's
  `/etc/passwd`. `user: "nobody"` fails if the image has no such entry; `user: "65534:65534"` always
  works.
- **Images that start as root on purpose.** Postgres, Redis and nginx all start as root, do setup
  (chown the data directory, bind a low port, autotune a config file), then drop to an unprivileged
  user. Forcing `user:` on them skips the setup, so you must do its work yourself - which is exactly
  what exercise 1 makes you discover.

The UIDs those images drop to, measured in exercise 1: nginx `101:101`, Postgres `70:70`, Redis
`999:1000`.

**What running as non-root actually buys.** Measured against eleven attacker actions in exercise 1:
**one**. It stopped an attacker overwriting the application's own source code, because that code was
copied root-owned and read-only. It did not stop writing to `/home/node`, writing and executing a
payload in `/tmp`, reaching the internet, or reading the database password - because the process owns
its home directory, `/tmp` is world-writable, egress is a network question, and `/proc/1/environ` is
readable by the process that owns the process.

Non-root is a floor, not a ceiling.

## 3. Capabilities

Linux split root's powers into about forty **capabilities**. Docker grants a container roughly
fourteen of them by default, including:

| Capability | What it allows | Who needs it |
| --- | --- | --- |
| `CAP_CHOWN` | Change any file's owner | Image entrypoints that `chown` a data directory |
| `CAP_DAC_OVERRIDE` | Bypass all file permission checks | Almost nothing |
| `CAP_SETUID` / `CAP_SETGID` | Become another user | Entrypoints that drop privileges |
| `CAP_NET_BIND_SERVICE` | Bind ports below 1024 | A server on port 80 |
| `CAP_NET_RAW` | Raw sockets: `ping`, packet crafting, ARP spoofing | Diagnostics |
| `CAP_MKNOD` | Create device nodes | Almost nothing |

```yaml
cap_drop: [ALL]
cap_add: [NET_BIND_SERVICE]     # only if you actually need it
```

**Why drop capabilities when the process is already non-root and `CapEff` is all zeros?** Because
`CapEff` describes *this* process right now, and the thing you are defending against is a *different*
process. Each container has a **bounding set** that caps what any process in it can ever hold. If an
attacker reaches a setuid binary, or the application spawns something, or a bug lets them become
UID 0, the bounding set is what stops them picking up the full default fourteen. Exercise 1's probes
6 to 11 run as UID 0 deliberately for this reason: defence in depth means your controls still hold
after the first one fails.

**`no-new-privileges`** is a one-way flag on the process that makes `execve` refuse to grant more
privilege than the caller had - which disables setuid binaries entirely:

```yaml
security_opt:
  - no-new-privileges:true
```

Exercise 1 runs `sudo` three ways in the same image to separate the two mechanisms:

| Run | Result |
| --- | --- |
| Default | `uid=0(root)` - sudo worked, the "non-root" image became root |
| `--cap-drop ALL` | `sudo: unable to change to root gid: Operation not permitted` |
| `--security-opt no-new-privileges:true` | `sudo: The "no new privileges" flag is set, which prevents sudo from running as root.` |

Both block it. They are not the same control: dropping capabilities removes the powers, while
`no-new-privileges` removes the *transition*. Set both.

**And neither is enough on its own.** A UID 0 process with every capability dropped still appended to
`/etc/passwd` in exercise 1, because writing a file you own needs no capability at all. Only
`--read-only` stopped it:

```
UID 0 with --cap-drop ALL, writable rootfs:  /etc/passwd written
UID 0 with --cap-drop ALL, --read-only:      can't create /etc/passwd: Read-only file system
```

## 4. Read-only root filesystems and `tmpfs`

```yaml
read_only: true
tmpfs:
  - /tmp:rw,noexec,nosuid,nodev,size=16m
```

`read_only: true` mounts the container's root filesystem read-only. Named volumes and bind mounts
mounted into it are unaffected - they have their own mount options - so a database with a volume at
`/var/lib/postgresql/data` can still write its data while everything else is frozen.

The work is in finding what each service genuinely needs to write. Measured in exercise 1:

| Service | Needs to write |
| --- | --- |
| Node API and worker | `/tmp` only |
| nginx | `/var/cache/nginx`, `/var/run` |
| Postgres | its data volume, plus `/var/run/postgresql` for the socket and `/tmp` |
| Redis | `/data` if persistence is on, `/tmp` otherwise |

The `tmpfs` options matter as much as the mount:

- **`noexec`** - a payload written to `/tmp` cannot be executed. This is what turns exercise 1's
  probe 3 from `ALLOWED` to `blocked`; without it, a read-only rootfs plus a writable `/tmp` is still
  a working launcher.
- **`nosuid`** - setuid bits on files there are ignored.
- **`nodev`** - device nodes there do not work.
- **`size=`** - always set it. A `tmpfs` with no size can grow to half the host's RAM and become a
  denial of service that no memory limit catches, because `tmpfs` is accounted to the page cache.

One honest limitation: an attacker who can run `node -e '...'` does not need to write an executable
file. `noexec` stops dropped binaries and shell scripts, not an interpreter that is already in the
image. It is a real control with a known edge.

## 5. The Docker socket is the whole machine

The Docker daemon runs as root and exposes its entire API on `/var/run/docker.sock`. Anything that
can talk to that socket can ask the daemon to create a container - with any image, any user, any
mount. Exercise 1 does it in one line:

```bash
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:29-cli \
  docker run --rm -v /:/host alpine:3.22 head -1 /host/etc/shadow
```

The container that "only has the socket" reads the host's shadow file. There is no privilege
escalation here and no exploit; this is the API working correctly. **Access to the Docker socket is
equivalent to root on the host**, and no amount of `cap_drop`, `read_only` or non-root on the
container holding it changes that.

This matters because so many useful things ask for it: monitoring agents, log shippers, CI runners,
Traefik, Watchtower, "Docker-in-Docker" test suites, and most IDE integrations. Granting it is a
decision to give that vendor root on the host, and it should be written down as such.

The alternatives, in rough order of how much they cost you:

- **A socket proxy** (for example `tecnativa/docker-socket-proxy`) in front of the real socket,
  allowing only the endpoints the agent needs - usually `GET /containers/json`. Cheap, and it turns
  "root on the host" into "can list containers". Still a network path to the daemon.
- **Rootless Docker**, where the daemon itself runs as an unprivileged user with a user namespace.
  The socket is then root *in that namespace*, which maps to one unprivileged host user. The costs
  are real: no binding ports below 1024 without extra setup, slower overlay networking, and some
  storage drivers unavailable.
- **User namespace remapping** (`userns-remap`) on a normal daemon, which maps container UID 0 to an
  unprivileged host UID. Does not protect the socket itself, but limits what a container breakout
  reaches.
- **Not mounting it.** The option people skip past. Most agents have a mode that reads cgroup and
  `/proc` data instead, which is strictly less powerful and usually enough.

## 6. Memory limits and the OOM killer

```yaml
mem_limit: 128m
memswap_limit: 128m     # equal to mem_limit = no swap
```

`--memory` (Compose: `mem_limit`) sets the cgroup memory maximum. **`--memory-swap` defaults to twice
`--memory`**, which means the default configuration lets a container use another 128 MB of swap
before anything is killed - so the limit you think you set is not the limit that applies. Setting
them equal disables swap for that container, which is what you want for a latency-sensitive service.

When a container exceeds the limit, the kernel's OOM killer kills a process inside it. If that
process is PID 1, the container dies with **exit code 137** - which is `128 + 9`, SIGKILL - and
`docker inspect` records `OOMKilled: true`.

Exercise 2 produces four different failures from the same program, and the differences are the whole
lesson:

| Scenario | Exit | `OOMKilled` | Evidence the app left |
| --- | --- | --- | --- |
| Off-heap buffers, `--memory 128m` | 137 | true | Nothing. Killed mid-allocation |
| Off-heap buffers, swap disabled | 137 | true | Nothing, and it died 1.5 s sooner |
| JS heap, swap disabled | 137 | true | Nothing |
| JS heap with `--max-old-space-size=64` | 139 | **false** | `FATAL ERROR: Reached heap limit` |

**Exit 137 with no log line is the signature of an external kill.** The process got no chance to say
anything, because SIGKILL cannot be handled. Exit 139 with a stack trace means the runtime hit its
*own* ceiling first and crashed itself, which is far easier to debug.

A diagnostic rule worth memorising:

| `OOMKilled` | Exit | `RestartCount` | What happened |
| --- | --- | --- | --- |
| true | 137 | 0 | PID 1 was OOM-killed; no restart policy |
| true | 137 | > 0 | OOM-killed and restarted; check the memory limit |
| **true** | **0 or running** | 0 | **A child process was killed, not PID 1.** The container is still up and partly broken |
| false | 137 | any | Something else sent SIGKILL - `docker kill`, or a stop that timed out |
| false | 139 | any | The process died on SIGSEGV or killed itself; read its logs |

That third row surprises people. Exercise 2 OOM-kills a child process inside the API container: the
container stays `running`, keeps serving requests, and `OOMKilled` is `true`. The kernel's own count
is in `memory.events`:

```bash
docker exec api cat /sys/fs/cgroup/memory.events     # oom_kill 1
```

**Runtimes do not read the container limit.** This is the single most expensive misunderstanding in
the section. Measured in exercise 2:

| Container limit | V8's default heap ceiling |
| --- | --- |
| 64 MB | 259 MB |
| 128 MB | 259 MB |
| 256 MB | 259 MB |
| 512 MB | 259 MB |
| 1 GB | 560 MB |
| 2 GB | 1120 MB |

Below about 512 MB, Node's default heap ceiling is a constant 259 MB regardless of the limit. A
container limited to 128 MB is running a process that believes it may use 259 MB of JavaScript heap
alone. It will be OOM-killed with no error message, every time, and nothing in the application logs
will say why. The fix is to tell the runtime:

```yaml
environment:
  NODE_OPTIONS: --max-old-space-size=64     # about half the container limit
```

The JVM's equivalent is `-XX:MaxRAMPercentage` (modern JVMs do read cgroup limits, but the default
fraction may not be what you want). Postgres needs `shared_buffers` and `work_mem` sized by hand, and
`shm_size` raised from Docker's 64 MB default for parallel queries.

**Sizing the limit.** Measure the peak under realistic load, then add headroom for growth and for
allocations your load test did not trigger. Exercise 2 measured the API peaking at 55.8 MiB under
`POST /jobs` at concurrency 20, and set the limit to 128 MB - roughly 2.3x the peak. Round numbers
chosen without measuring are how you get both the service that OOMs under its first traffic spike and
the one reserving 2 GB to use 60 MB.

## 7. CPU limits and throttling

```yaml
cpus: 2.0        # quota: 200% of one CPU per period
cpu_shares: 512  # weight: only matters when CPUs are contended
```

`cpus` is a hard **quota** enforced per 100 ms period by cgroup v2's `cpu.max`. When a container uses
its whole quota within a period, every thread is stopped until the next one - that is **throttling**,
and it shows up as latency, not as an error. `cpu_shares` is a relative **weight** used only when the
host is oversubscribed, and it limits nothing on an idle machine.

The evidence lives in `cpu.stat`:

```bash
docker exec api cat /sys/fs/cgroup/cpu.stat
# nr_periods 104
# nr_throttled 0
# throttled_usec 0
```

**Always check `nr_throttled` before blaming a CPU limit.** Exercise 2 found what looked like a 25%
throughput drop after applying limits, and the honest answer was that the limits had nothing to do
with it. Three experiments settled it:

| Run | Throughput | Throttled periods |
| --- | --- | --- |
| As sized (`cpus: 2.0`) | 17251 rps | 0 of 104 |
| Quota removed (`--cpus 0`) | 17547 rps | 0 of 104 |
| Quota restored | 17353 rps | 0 of 104 |
| Heap ceiling also removed | 17259 rps | 0 of 104 |

Zero throttled periods in every case: the quota was never reached, so it could not have cost
anything. The variation was run-to-run noise. A separate test with the quota deliberately lowered to
`cpus: 1.0` shows what a real limit cost looks like - 839 rps falling to 569, with the database
throttled in 99 of 123 periods and 10 seconds of accumulated throttling.

The method generalises: **change one thing, measure, change it back, measure again.** A single
before-and-after pair cannot tell a real effect from variance.

One trap specific to containers: **programs that autotune from the host's CPU count do not see your
quota.** nginx's `worker_processes auto` starts one worker per *host* CPU - 12 on the machine these
solutions were measured on - inside a container allowed half a CPU. Pin it explicitly. The same
applies to Go's `GOMAXPROCS` (use `automaxprocs`), Node's cluster module, and most thread pools.

## 8. PID limits

```yaml
pids_limit: 64
```

A fork bomb does not need much memory or CPU; it needs process table entries, and without a limit it
exhausts the host's. `pids_limit` caps the number of tasks in the container's cgroup. Over the limit,
`fork()` returns **EAGAIN**, which surfaces in applications as "resource temporarily unavailable" or
a thread pool that silently stops growing.

Measured in exercise 2 with `--pids-limit 32`: Node alone uses 7 tasks (the main thread plus libuv's
default pool of 4 and V8's helpers), 25 of 100 attempted children started, and 75 failed with EAGAIN.
Unlimited, all 100 started and `pids.current` reached 107.

Size it from the real count, not a guess: `docker exec <c> cat /sys/fs/cgroup/pids.current` while
under load, then leave room. Remember that threads count as tasks, so a Java service with a 200-thread
pool needs a limit well above 200.

## 9. Health checks: liveness, readiness, and what Docker does with them

```yaml
healthcheck:
  test: ["CMD", "wget", "-q", "-T", "2", "-O", "/dev/null", "http://127.0.0.1:3000/health"]
  interval: 5s
  timeout: 2s
  retries: 3
  start_period: 20s
  start_interval: 1s
```

A container is `starting` until the first success or until `retries` consecutive failures after
`start_period`, then `healthy` or `unhealthy`. **Worst-case detection time is roughly
`retries × (interval + timeout)`** - here 3 × 7 s = 21 s. Exercise 3 measured 17.9 s for a wedged
API, with health-check cycles 7.0 s apart, matching `interval + timeout` because each attempt ran to
the full timeout.

Two things to know about the arithmetic. `start_period` gives a slow starter time to boot without
counting failures; `start_interval` (Engine 25+) polls faster during that window so a fast starter is
marked healthy quickly instead of waiting a full `interval`. And `timeout` must be shorter than
`interval`, or checks overlap.

**The most important fact about health checks in plain Docker: the Engine does not act on them.** An
`unhealthy` container keeps running, keeps its network alias, and keeps receiving traffic. Nothing
restarts it. `restart: unless-stopped` responds to the container *exiting*, not to it being
unhealthy. Exercise 3 watched a wedged API sit `unhealthy` with `restarts=0` indefinitely.

What a health check *is* used for:

- `depends_on: { db: { condition: service_healthy } }`, which gates **startup order** only. Once the
  dependency is up, Compose stops caring.
- `docker compose up --wait`, which fails if a service does not become healthy.
- Swarm and Kubernetes, which do act - Swarm reschedules, Kubernetes restarts on a failed liveness
  probe and removes the pod from the Service on a failed readiness probe.
- Your monitoring, which can alert on `.State.Health.Status`.

**Liveness versus readiness** is the distinction that prevents the worst outage. Liveness asks "is
this process still working?"; readiness asks "should it receive traffic right now?". A dependency
being down is a *readiness* failure, and restarting makes it worse - you lose warm caches and
in-flight work while fixing nothing.

Exercise 3 stopped the database under a running API:

```
+5.0s  db stopped: api health=healthy, GET /ready -> 503, GET /health -> 200
+24.7s db stopped: api health=healthy, GET /ready -> 503, GET /health -> 200
db started again:  api health=healthy, GET /ready -> 200, restarts=0
```

The API stayed healthy throughout, because `/health` checks only that the event loop responds. Had
the health check pointed at `/ready`, the container would have been marked unhealthy for a fault in a
different service - and in Kubernetes, restarted in a loop until the database came back.

Rules:

- The **liveness** endpoint must not touch dependencies. Keep it trivial.
- The **readiness** endpoint checks the dependencies this service needs to serve a request, and the
  load balancer reads it.
- Use `CMD` (exec form), not `CMD-SHELL`, unless you need a shell. A shell is another process and
  another failure mode.
- Prefer a tool already in the image. A healthcheck that needs `curl` is a reason the image now ships
  `curl`, which is a reason an attacker now has `curl`.
- `HEALTHCHECK NONE` in a Dockerfile disables one inherited from a base image.

## 10. Restart policies and back-off

| Policy | Restarts on crash | Restarts on `docker stop` | Restarts on daemon start |
| --- | --- | --- | --- |
| `no` (default) | no | no | no |
| `on-failure[:N]` | yes, non-zero exit, up to N | no | yes, if it was running |
| `always` | yes, any exit | no (until the daemon restarts) | yes, always |
| `unless-stopped` | yes, any exit | no | only if not manually stopped |

`unless-stopped` is usually the right default for a long-running service: it survives reboots but
respects an operator who deliberately stopped something.

Docker applies an **exponential back-off** starting at 100 ms and doubling, to stop a crash loop
consuming the host. Exercise 3 measured the gaps for a container exiting immediately with code 3:

```
start 2 at +0.50s   (waited 0.50s)
start 3 at +0.90s   (waited 0.40s)
start 4 at +1.60s   (waited 0.70s)
start 5 at +2.70s   (waited 1.10s)
start 6 at +4.60s   (waited 1.90s)
start 7 at +8.00s   (waited 3.40s)
final: status=exited exit=3 restarts=6
```

Doubling, as documented, with `on-failure:6` stopping after six attempts.

**The back-off resets after roughly 10 seconds of successful uptime, and that is the trap.** A
process that crashes *slowly* never backs off at all. Exercise 3 ran one that crashes after 12
seconds, watched for 75 seconds:

```
start 2 at +12.40s   (0.40s of back-off after the crash)
start 7 at +74.60s   (0.40s of back-off after the crash)
restart count after 75 s: 6
```

Six restarts in 75 seconds, each after 0.4 s. Every crash looks like a first crash. This is the shape
of a memory leak that takes a few minutes to OOM, or a connection pool that exhausts under load - and
`docker ps` shows `Up 8 seconds` each time you look, so it reads as healthy. **Monitor
`RestartCount`, not uptime.**

## 11. Signals, PID 1 and graceful shutdown

`docker stop` sends **SIGTERM** to PID 1, waits for the grace period (10 s by default,
`stop_grace_period` in Compose), then sends **SIGKILL**. A correct shutdown means: stop accepting new
work, finish what is in flight, close connections, exit 0 - inside the grace period.

PID 1 in a namespace is special: **the kernel does not apply default signal actions to it.** A
process that has not installed a SIGTERM handler simply ignores it, where any other process would
die.

Exercise 3 stopped the API four ways with 20 requests in flight:

| Setup | PID 1 | Stop took | Exit | Clients saw |
| --- | --- | --- | --- | --- |
| `CMD ["node", "src/api.js"]` | `node` | **1.7 s** | **0** | 20 × 200 |
| `sh -c "node src/api.js"` | `sh` | 12.6 s | 137 | 20 × 200 |
| `sh -c ...` plus `init: true` | `docker-init` | 0.7 s | 143 | **20 × ECONNRESET** |
| `sh -c ...` plus `stop_grace_period: 2s` | `sh` | 2.6 s | 137 | 20 × 200 |

Read the second row first. `sh` received SIGTERM, had no handler, and - as PID 1 - ignored it. It
never forwarded anything to `node`. The container sat there for the full 12-second grace period and
was then SIGKILLed: exit 137, no shutdown log, and the only reason clients saw no errors is that the
requests happened to finish before the kill. **A `sh -c` wrapper silently converts graceful shutdown
into a hard kill**, and because the usual test is "stop it with nothing running", nobody notices.

The third row is the interesting one, because `init: true` looks like the fix and is not. `tini`
becomes PID 1 and does forward SIGTERM to `sh`, which still has no handler - but now it is *not*
PID 1, so the kernel's default action applies and it dies immediately, taking the connections with
it. **Faster and worse**: exit 143 (`128 + 15`), 0.7 s, and all 20 clients got ECONNRESET. `init:
true` solves zombie reaping and signal forwarding; it does not give a process a signal handler.

The fourth row shows `stop_grace_period` shortening the wait without fixing anything: still exit 137,
still no graceful shutdown, just 10 seconds less of it.

So:

- **Use the exec form.** `CMD ["node", "src/api.js"]`, never `CMD node src/api.js`.
- If you genuinely need a shell, `exec` the real process: `sh -c 'exec node src/api.js'`.
- **Handle SIGTERM in the application**: stop the listener, drain, close pools, exit 0. The API's
  handler drained 20 in-flight requests in 1059 ms.
- Set `stop_grace_period` **longer** than your worst realistic drain, not shorter.
- Use `init: true` for images that spawn children and leave zombies - but not as a substitute for a
  signal handler.
- Check `STOPSIGNAL` if the application expects something else; nginx wants SIGQUIT for a graceful
  stop, and Docker's default SIGTERM makes it exit fast and drop connections.

## 12. Secrets at runtime

**Why `environment:` leaks.** Exercise 4 searched for a password delivered that way and found it in
four places:

- `docker compose config` - the rendered configuration, which people paste into tickets and CI logs.
- `docker inspect` (`Config.Env`) - and `docker inspect` is not a privileged view; anyone in the
  `docker` group can run it, and so can anything with the socket.
- `/proc/1/environ` inside the container - readable by the process, therefore readable by whatever
  compromises it.
- **The environment of every child process.** Environments are inherited. A shell-out, a crash
  reporter, a `postinstall` script - all of them receive the password.

It was *not* found in the container logs (because the application logs `pgPasswordSet: true`, never
the value) or in `docker history` (because it was never baked into the image). Both of those are
properties of other decisions, not of environment variables.

A detail worth knowing: the official Postgres entrypoint unsets `POSTGRES_PASSWORD` from its own
environment after use, so `db: /proc/1/environ` came back clean - and the password was still found in
`docker inspect db`, because that comes from the container's stored configuration rather than from
PID 1's memory. **An image author doing their best cannot fix a delivery mechanism that is wrong.**

**What a Compose secret actually is: a read-only bind mount of a host file at `/run/secrets/<name>`.**
Nothing more.

```yaml
secrets:
  db_password:
    file: ./secrets/db_password.txt

services:
  db:
    secrets: [db_password]
    environment:
      POSTGRES_PASSWORD: !reset null
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
```

The `*_FILE` convention - supported by the Postgres, MySQL, Redis and many other official images -
means "read the value from this path". Implement it in your own applications too; it is a dozen lines
and it is what makes a secret manager easy to adopt later.

Four traps, all measured in exercise 4:

- **`!reset` does not survive a YAML merge key.** Written inside a block shared via `<<: *anchor`, it
  is silently ignored and the variable stays. Write it per service, and **grep the rendered
  configuration rather than reading the source**: `docker compose config | grep PGPASSWORD`.
- **Interpolation happens before merging.** If the base file says `${PGPASSWORD:?required}`,
  `!reset` cannot stop it being required. Keep a placeholder in `.env` and the real value only in the
  secret file.
- **The trailing newline.** `echo pass > file` writes 25 bytes for a 24-character password. The
  Postgres entrypoint strips one trailing newline; a client that reads the file verbatim sends
  `"pass\n"` and gets `28P01 password authentication failed` - with a password that looks perfect in
  every log and editor. Strip it on both sides.
- **`uid`, `gid` and `mode` on a Compose secret are Swarm-only** and silently ignored by Compose.
  Set the host file's ownership and permissions yourself.

**Rotation.** `initdb` runs exactly once, on an empty data directory. Changing the secret file and
restarting does *not* change the database password; it changes what the clients send. Exercise 4
measured the result: `migrate` exits 1 with SQLSTATE `28P01`, `api` never leaves `created` because
`depends_on` gates it, and the proxy returns 502 - an outage two services away from the change. The
fix is to change both sides: `ALTER ROLE app WITH PASSWORD '...'` and then the file.

**What file secrets do not give you**: no encryption at rest, no access audit, no expiry, no
revocation, and no way to tell whether a secret has leaked. The host file is plaintext, the bind
mount's source path is in `docker inspect`, and anyone who can `docker exec` can read
`/run/secrets/`. Those properties come from a secret manager - Vault, AWS Secrets Manager, SOPS with
age - and the container side stays identical: the manager writes a file, the application reads it.
Moving from `environment:` to `secrets:` is the step that makes adopting one easy, which is most of
its value.

For comparison: **Swarm** secrets are encrypted in the Raft log and mounted as `tmpfs`, which is
genuinely better. **Kubernetes** Secrets are base64-encoded, *not* encrypted, unless encryption at
rest is explicitly enabled on etcd.

## 13. Logs and metrics

Docker's default logging driver is `json-file`, and **it does not rotate by default.** Exercise 2
flooded a container's log and measured what each configuration kept:

| Configuration | Kept | Oldest line still present? |
| --- | --- | --- |
| `json-file`, no options | 20.0 MB and growing | yes |
| `json-file`, `max-size=1m max-file=3` | 1.8 MB | no |
| `local`, no options | 20.0 MB | yes (the 20 MB × 5 default was not reached) |
| `local`, `max-size=1m max-file=3` | 1.9 MB | no |
| `none` | nothing | `docker logs` errors |

An unrotated log on a chatty service fills the disk, and a full disk takes down every container on
the host, not just the noisy one. The `local` driver is a better default than `json-file`: it is
compressed, faster, and ships with rotation configured (20 MB × 5). Its one cost is that `docker logs`
is the only reader - the file format is not JSON.

```yaml
x-logging: &logging
  driver: local
  options:
    max-size: 10m
    max-file: "3"

services:
  api:
    logging: *logging
```

Set it on the daemon (`/etc/docker/daemon.json`) so every container gets it, and per service for the
ones that need something different. Note that changing the daemon default only affects **new**
containers.

Log to **stdout and stderr**, in **JSON**, with a level and a request identifier. Never log secrets,
tokens, full request bodies or personal data - and remember that a stack trace can contain a
connection string. Structured output is what makes a log aggregator useful; an unstructured line is a
string someone will write a fragile regex against.

For metrics, `docker stats` is a sampling view, good for finding a peak and useless for history. The
real sources are the cgroup files, which is what exercise 2 reads directly:

```bash
docker exec c cat /sys/fs/cgroup/memory.events   # oom_kill count
docker exec c cat /sys/fs/cgroup/cpu.stat        # nr_throttled, throttled_usec
docker exec c cat /sys/fs/cgroup/pids.current
```

cAdvisor or the daemon's own Prometheus endpoint turn those into time series. The three container
metrics worth alerting on before anything else: **`container_memory_working_set_bytes` against the
limit**, **`container_cpu_cfs_throttled_periods_total`**, and **restart count**.

## 14. Scanning, SBOMs, attestations and triage

A scanner identifies packages and looks them up in a vulnerability database. Everything useful and
everything misleading about scanning follows from that sentence.

**Findings are mostly about your base image, not your code.** Exercise 5 scanned the same application
three ways:

| Image | Base | npm in the runtime layer? | HIGH + CRITICAL |
| --- | --- | --- | --- |
| `week06-node:before` | `node:20.18-alpine` | yes | 64 |
| `week06-node:alpine` | `node:24-alpine`, multi-stage | yes | 22 |
| `week07-jobs:1.0` | `node:24-alpine`, npm deleted | no | 0 |

Bumping the base removed all 27 Alpine OS findings. Deleting npm removed the remaining 22, all of
which were in npm's bundled copy of `tar`. Note that a multi-stage build was **not** enough on its
own, because `node:*-alpine` installs npm in the base layer - and upgrading npm would not have
helped, because the version shipping those 22 advisories was current.

Two numbers in that table are worth arguing with:

- **Size is not a security metric.** The 48.6 MB image had 64 findings; the 63.9 MB one had none.
- **`--ignore-unfixed` changed nothing.** Every finding had a fix available. "Most of these are
  unfixable" is an empirical claim; measure it before you make it.

**An SBOM is an inventory, and it has holes.** Trivy's CycloneDX SBOM for `week07-jobs:1.0` lists 56
components - 55 libraries and one operating system, including 19 Alpine packages - with resolvable
identifiers like `pkg:npm/pg@8.23.1`. **Node.js itself is not in it.** Scanners find packages by
asking package managers what they installed, and the official `node` images unpack a release tarball
into `/usr/local` rather than installing through `apk`. No package manager knows it is there, so no
analyser lists it. The component with the longest CVE history in the image is the one the SBOM cannot
name - which means a process built entirely on SBOM scanning structurally cannot see Node.js.

**Scanning an SBOM instead of an image** gives identical results from an input 134 times smaller
(362 KB versus 48.6 MB). That is why SBOMs are worth storing: when a new advisory lands, "which of
our 300 releases shipped this?" is a one-minute loop over stored SBOMs instead of 300 registry pulls,
and it still works for images that have been deleted. The catch is that an SBOM scan can only find
what the SBOM lists, so the generator's blind spots are frozen into the artifact permanently.

**Attestations** are SBOM and provenance documents produced *by the builder, during the build*, and
pushed to the registry alongside the image:

```bash
docker buildx create --name b --driver docker-container      # the default driver cannot do this
docker buildx build --sbom=true --provenance=mode=max -t REG/app:1.0 --push .
docker buildx imagetools inspect REG/app:1.0 --format '{{json .Provenance}}'
```

The tag then holds two manifests under an OCI index: the image, and one with platform
`unknown/unknown` annotated `vnd.docker.reference.type: attestation-manifest`. Old tooling skips it,
which is how attestations ship without breaking anything.

BuildKit's SBOM is SPDX (Trivy's was CycloneDX) and listed 57 packages against Trivy's 56. Two tools
with different analysers will never agree exactly - **never gate CI on cross-tool count equality.**
The difference that matters is not the count but the provenance: anyone can generate an SBOM for a
finished image, including an attacker describing a tampered one. Week 08 signs these, which is what
makes them evidence.

`--provenance=mode=max` records `resolvedDependencies`: every external input pinned by digest,
including the base image. That is exactly the gap the SBOM left - it names the `node:24-alpine`
digest that no analyser could see. `builder.id` is empty for a local build and carries the workflow
URL in CI, which is where provenance stops being a record and starts being a claim someone can check.

**Triage.** Zero findings is not the goal; a defensible decision for every finding is. Classify each
one as **fix**, **accept with a reason and an expiry**, or **not reachable**, and record where it
lives (`PkgPath`), whether the running application can execute it, and who owns the decision. Rolling
up per package is usually right: all 22 CVEs in npm's bundled `tar` have one location, one
reachability answer and one fix.

```yaml
# .trivyignore.yaml
vulnerabilities:
  - id: CVE-2026-59873
    paths:
      - usr/local/lib/node_modules/npm/node_modules/tar/package.json
    statement: >-
      npm's bundled tar, used only when extracting a package tarball. The runtime container
      installs nothing, so no untrusted archive is ever extracted.
    expired_at: 2027-03-31
```

- **One entry per CVE**, because Trivy supports no wildcard in `id`. The friction is the feature: you
  cannot silence a class of findings without reading them. A script that generates this file from
  scan output defeats the entire mechanism.
- **`paths` scopes the suppression** so an excuse written for npm's `tar` does not silence an
  application dependency on `tar` added next year.
- **`expired_at` is what makes it safe.** Exercise 5 left one entry with a date in the past and
  measured the result: still reported. "npm is never invoked at runtime" is true until someone adds a
  `postinstall` hook or debugs with `docker exec ... npm ls`. An entry without an expiry outlives the
  reasoning behind it, invisibly.

And the measured punchline: five carefully-reasoned suppressions moved the count from
`CRITICAL=4 HIGH=60` to `CRITICAL=2 HIGH=58` and **the gate still failed**. That is the correct
outcome. The 27 OS findings were genuinely reachable, and no YAML changes that. **An ignore file keeps
a backlog legible; it is not a way to get to green.** A current base image is.

Finally, know what your scanner reads. `trivy config` on this week's exercise directory reported
`0 misconfigurations` - having parsed exactly two Dockerfiles, because **it has no Docker Compose
parser.** Every control exercise 1 added lives in Compose and is invisible to it; deleting all of
them would still print `0`. A config scanner reporting "clean" may simply not be reading your files.

## 15. What this week does not cover

Worth knowing the edges of what you have learned.

- **Seccomp and AppArmor/SELinux profiles.** Docker applies a default seccomp profile blocking about
  44 syscalls, which is doing quiet work underneath everything here. Writing a custom profile is a
  real technique and out of scope.
- **gVisor and Kata Containers**, which give a container a separate kernel or a lightweight VM. The
  answer when "the container boundary is not a security boundary" is not acceptable.
- **Runtime detection** (Falco, eBPF tooling). Everything this week is preventative; none of it tells
  you an attack is in progress.
- **Image signing and verification**, which is Week 08.
- **Orchestrator-level concerns**: pod security standards, network policies, admission control,
  multi-node scheduling, and the autoscaling that makes resource limits interact with placement.
- **Secret managers in anger**: dynamic credentials, lease renewal, and the operational work of
  rotating something that twelve services hold.
