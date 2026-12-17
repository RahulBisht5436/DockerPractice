# Exercise 3 - Explanation

## The full run

```
== A. running is not serving (base stack, no healthcheck) ==
  GET / through the proxy, 5 s timeout: 000 after 5.004373s
  docker compose ps: api=Up 6 seconds
  State.Status:      running, restarts=0

== B1. detect it: healthcheck added ==
  healthcheck: ["CMD","wget","-q","-T","2","-O","/dev/null","http://127.0.0.1:3000/health"] interval=5s timeout=2s retries=3
     2.0s  >>> SIGUSR2 sent: API wedged
      0.0s  running health=healthy streak=0 restarts=0 exit=0 oom=false
      5.9s  running health=healthy streak=1 restarts=0 exit=0 oom=false
     12.9s  running health=healthy streak=2 restarts=0 exit=0 oom=false
     19.9s  running health=unhealthy streak=3 restarts=0 exit=0 oom=false
     27.0s  running health=unhealthy streak=4 restarts=0 exit=0 oom=false
     34.0s  running health=unhealthy streak=5 restarts=0 exit=0 oom=false
  last health log entry: -1 Health check exceeded timeout (2s): wget: download timed out

== B2. liveness versus readiness during a database outage ==
  +5.0s  db stopped: api health=healthy, GET /ready -> 503, GET /health -> 200
  +11.6s db stopped: api health=healthy, GET /ready -> 503, GET /health -> 200
  +18.1s db stopped: api health=healthy, GET /ready -> 503, GET /health -> 200
  +24.7s db stopped: api health=healthy, GET /ready -> 503, GET /health -> 200
  db started again:   api health=healthy, GET /ready -> 200, restarts=0

== C1. crash loop back-off: exit 3 immediately, --restart on-failure:6 ==
  start 1 at +  0.00s
  start 2 at +  0.50s   (waited 0.50s)
  start 3 at +  0.90s   (waited 0.40s)
  start 4 at +  1.60s   (waited 0.70s)
  start 5 at +  2.70s   (waited 1.10s)
  start 6 at +  4.60s   (waited 1.90s)
  start 7 at +  8.00s   (waited 3.40s)
  final: status=exited exit=3 restarts=6

== C2. a process that crashes after 12 s of running, --restart always, observed for 75 s ==
  start 1 at +  0.00s
  start 2 at + 12.40s   (0.40s of back-off after the crash)
  start 3 at + 24.90s   (0.50s of back-off after the crash)
  start 4 at + 37.30s   (0.40s of back-off after the crash)
  start 5 at + 49.80s   (0.50s of back-off after the crash)
  start 6 at + 62.20s   (0.40s of back-off after the crash)
  start 7 at + 74.60s   (0.40s of back-off after the crash)
  restart count after 75 s: 6

== D. stopping the API with 20 requests in flight ==
-- graceful (exec form, node is PID 1)
   processes: 1=MainThread 24=ps
   stop signal: SIGTERM, grace period: 12 s
   stop took:   1.7 s
   api exit:    0
   clients saw: statuses {"200":20} errors {}
   api log:
     shutdown started: no new connections, draining in-flight requests inFlight:20
     shutdown complete drainedInMs:1059
-- sh -c wrapper
   processes: 1=sh 8=MainThread 26=ps
   stop took:   12.6 s
   api exit:    137
   clients saw: statuses {"200":20} errors {}
   api log:
     (nothing: the API never logged a shutdown)
-- sh -c wrapper + init=true
   processes: 1=docker-init 7=sh 9=MainThread 27=ps
   stop took:   0.7 s
   api exit:    143
   clients saw: statuses {} errors {"ECONNRESET":20}
   api log:
     (nothing: the API never logged a shutdown)
-- sh -c wrapper + stop_grace_period 2s
   processes: 1=sh 8=MainThread 26=ps
   stop signal: SIGTERM, grace period: 2 s
   stop took:   2.6 s
   api exit:    137
   clients saw: statuses {"200":20} errors {}
   api log:
     (nothing: the API never logged a shutdown)
```

## Part A - the root cause, in one sentence

**Docker reported the container as `running` because PID 1 had not exited, and nothing in the
platform had ever asked the application whether it could serve a request.**

That is the whole of it. `State.Status: running` is a statement about a process table entry. The
wedged API still owns its socket and still accepts TCP connections - it simply never writes a
response, so the client sat there until its own 5-second timeout and reported HTTP `000`. Every
layer above was satisfied: `docker compose ps` said `Up`, the restart count was 0, the proxy kept
routing to it, and `docker compose up --wait` would have returned successfully.

This is the normal shape of the failure in production. Processes rarely exit cleanly when they break;
they deadlock, exhaust a connection pool, block the event loop, or wait forever on a dependency.
`SIGUSR2` in this application just makes it happen on demand.

## Part B1 - detecting it, and the arithmetic you must be able to do

The healthcheck is deliberately boring: `wget` against `/health` on `127.0.0.1`, every 5 seconds,
2-second timeout, 3 retries.

**Worst case from wedge to `unhealthy` = `retries x (interval + timeout)` = 3 x (5 + 2) = 21 s.**
The reason it is not `retries x interval` is that Docker starts counting the interval when the
previous check *finishes*, not when it started, and a check against a wedged service takes the entire
timeout to finish. The measured cycle length confirms it exactly: the watch printed changes at 5.9,
12.9, 19.9, 27.0 and 34.0 seconds, which is **7.0 seconds apart** - 5 s of interval plus 2 s of
hanging check.

The wedge landed at 2.0 s and `unhealthy` appeared at 19.9 s, so detection took **17.9 seconds**,
inside the 15 to 21 second window (15 s is the best case, if the first failing check begins
immediately after the wedge).

The failure itself is recorded honestly: `exit code -1`, `Health check exceeded timeout (2s)`.
A `-1` exit code in the health log means Docker killed the check, not that the check returned a
failure - useful, because it distinguishes "the service said no" from "the service said nothing".

Two details in `compose.health.yaml` are worth copying:

- **`start_period: 15s` with `start_interval: 1s`.** Failures during the start period do not count
  against `retries`, so a service that needs ten seconds to connect to Postgres is not killed for it,
  while the one-second start interval means `up --wait` returns as soon as it is genuinely ready
  rather than at the next 5-second boundary.
- **`wget`, not `node src/healthcheck.js`.** The image contains both. Spawning a second Node runtime
  every 5 seconds costs about 40 MB of RSS *inside the container's memory limit* and several entries
  against its `pids_limit` - a healthcheck that can trigger the very OOM kill it is supposed to
  detect. BusyBox `wget` costs a few hundred kilobytes. Use the compiled binary you already have; use
  the application's own checker only when there is nothing else (the Week 06 `scratch` image).

## The most important result in this exercise: nothing restarted it

The restart count is **0** on every line of part B1, from `healthy` through five failing checks, and
it is still 0 in part B2. The service had `restart: unless-stopped` the whole time.

**Docker Engine does not act on `unhealthy`.** A restart policy acts on one event only: PID 1
exiting. Health status is metadata - it is published, it is readable, and the engine itself does
nothing with it. Compose uses it in exactly one place, `depends_on: condition: service_healthy`,
which gates **startup ordering** and is never re-evaluated afterwards. The proxy in
`compose.health.yaml` waits for a healthy API before it starts, and then keeps sending traffic to it
forever regardless.

So if you need an unhealthy container to be replaced, you must add something:

| Approach | How it works | What it costs |
| --- | --- | --- |
| **The application exits itself** | A watchdog inside the process detects the stuck condition and calls `process.exit(1)`; the restart policy does the rest | No new infrastructure, and the restart is as fast as the detection. But the application has to be able to detect its own deadlock, and a bug in the watchdog is now a crash loop |
| **An orchestrator** | Kubernetes `livenessProbe`, Swarm, Nomad: the control plane owns health and replaces failing tasks | The correct answer, and a large step up in operational complexity |
| **An autoheal sidecar** (`willfarrell/autoheal` and similar) | A container watches the API for `unhealthy` and restarts those containers | **It needs `/var/run/docker.sock`**, which exercise 1 showed is root on the host. You are trading a liveness gap for a root-equivalent daemon |
| **A host supervisor** | systemd timer or a monitoring agent that runs `docker restart` | Same socket question, moved outside Docker |

For a single-host Compose deployment the honest answer is usually the first one, plus alerting on
`unhealthy` so that a human finds out. What you must not do is ship a healthcheck, see `unhealthy` in
`docker ps`, and assume something is acting on it.

## Part B2 - liveness is not readiness

With the database stopped for 25 seconds:

```
api health=healthy,  GET /ready -> 503,  GET /health -> 200,  restarts=0
```

That is the correct behaviour, and it is worth being precise about why.

- **`/health` (liveness) answers one question: is this process still able to run code?** It touches
  no dependency. It is the signal for "replace this container".
- **`/ready` (readiness) answers: should this instance receive traffic right now?** It checks
  Postgres and Redis with a 1.5-second timeout and returns 503 if either is down. It also returns 503
  while the process is draining. It is the signal for "take this instance out of the load balancer".

**If the Docker healthcheck called `/ready`, a 30-second database outage would mark every API
container unhealthy at the same moment.** On Docker alone that would merely be misleading. Under an
orchestrator that restarts unhealthy containers, it would kill every replica simultaneously, and they
would all come back cold, reconnect at once, and hit the recovering database with a thundering herd -
converting a recoverable dependency blip into a full outage with a slower recovery. The failure mode
has a name in every postmortem collection, and this is the configuration line that causes it.

The rule: **liveness checks only the thing a restart could fix.** A database outage is not fixed by
restarting the API, so it must not appear in the liveness check.

## Part C - restart back-off, and the hole in it

**C1, a container that exits immediately:** the waits were 0.5, 0.4, 0.7, 1.1, 1.9, 3.4 seconds -
roughly doubling. Docker's back-off starts at 100 ms and doubles after each failed start, capped at
one minute; the measured numbers are a little larger and a little noisy because they include the time
to create and start the container. The purpose is to stop a container that cannot possibly start from
consuming a core in a tight loop, and to leave a slow dependency time to appear.

**C2 is the one to remember.** A container that runs for 12 seconds and *then* crashes never backs
off at all: the delay stayed at 0.4 to 0.5 seconds for all six restarts across 75 seconds. Docker
resets the back-off once a container has been up for about 10 seconds, so anything that survives
longer than that is treated as a fresh start rather than a crash loop.

The practical consequences:

- A service crashing every 12 seconds will restart forever, at full speed, with no back-off and no
  log of distress from the engine. It can do this for weeks.
- `RestartCount` is therefore the signal that matters, and the useful alert is on its **rate** -
  "more than N restarts in an hour" - not on its value or on the container's current state. A
  container in this state is `running` and `healthy` almost all the time you look at it.
- `on-failure:N` caps the attempts (part C1 stopped at 6 and left the container `exited` with code
  3), while `always` and `unless-stopped` never give up. For a service, `unless-stopped` is usually
  right - it does not resurrect something an operator deliberately stopped when the daemon restarts.

## Part D - graceful shutdown, and two ways to get it wrong

| Variant | PID 1 | Stop took | Exit | Clients saw | App logged a shutdown? |
| --- | --- | --- | --- | --- | --- |
| Exec form (the image's own `CMD`) | `node` | **1.7 s** | **0** | 20 x 200 | Yes: drained in 1059 ms |
| `sh -c "node src/api.js; ..."` | `sh` | 12.6 s | 137 | 20 x 200 | No |
| Same wrapper + `init: true` | `docker-init` | 0.7 s | **143** | **20 x ECONNRESET** | No |
| Same wrapper + `stop_grace_period: 2s` | `sh` | 2.6 s | 137 | 20 x 200 | No |

**Row 1 - what correct looks like.** `node` is PID 1, so it receives SIGTERM directly. It stops
accepting connections, lets the 20 in-flight three-second requests finish, closes the pools, and
exits 0 after 1.7 s. Every client got a 200, and the application logged what it did.

**Row 2 - the wrapper, and why PID 1 is special.** With `sh -c`, the shell is PID 1 and `node` is its
child. The kernel gives PID 1 special treatment: signals with no installed handler are **discarded**
rather than applying their default action. `sh` installs no SIGTERM handler and does not forward
signals to the child it is waiting on, so the SIGTERM simply disappeared. Nothing happened for the
full 12-second grace period, then Docker sent SIGKILL and the container died with **137**.

Note what the client column says: `20 x 200`. The requests took 3 seconds and the grace period was
12, so from outside, this looks *fine*. The only visible symptoms are that every deployment takes 12
seconds longer than it should and that the application never logs a shutdown. This is why the bug is
so common and survives so long.

**Row 3 - `init: true` made it strictly worse.** `tini` becomes PID 1 and does forward SIGTERM to
`sh`. But `sh` is no longer PID 1, so the special treatment is gone and the default action applies:
`sh` dies instantly, without ever telling `node`. PID 1 has now exited, so the container is torn
down with `node` still mid-request, and all 20 clients got **ECONNRESET** 0.7 s in. The exit code
143 (`128 + 15`) even looks like a clean SIGTERM shutdown.

The lesson is precise: **an init process fixes zombie reaping and delivers signals to its own direct
child. It cannot make a shell forward a signal to the shell's child.** `init: true` is good practice
and it is not a substitute for an exec-form entrypoint.

**Row 4 - a shorter grace period does not fix a shutdown, it just truncates it.** Still exit 137,
still no log, just 10 seconds sooner. The clients saw 200 here only by timing: the requests were
already 2.5 s old when the stop began, so they finished inside the 2-second grace. Make the requests
longer than the grace period and this row becomes row 3.

**Choosing `stop_grace_period`.** It must be longer than the application's own shutdown budget, or
SIGKILL interrupts the drain and the careful code never runs. This API uses
`SHUTDOWN_TIMEOUT_MS=8000`, so the solution sets `stop_grace_period: 12s` - eight seconds of draining
plus room for connection teardown. The ordering to keep in mind is:

```
longest in-flight request  <  app shutdown timeout  <  stop_grace_period
```

Docker's default grace period is 10 seconds, which is shorter than many real request timeouts.

## How to tell these failures apart from the evidence

| Evidence | Diagnosis |
| --- | --- |
| Exit 0, shutdown logged, stop well inside the grace | Correct graceful shutdown |
| Exit **137**, stop took exactly the grace period | PID 1 ignored SIGTERM; almost always a shell wrapper. Not an OOM kill - check `OOMKilled` (exercise 2) |
| Exit **143**, instant stop, clients see resets | PID 1 took the signal and died without draining |
| `running`, `healthy`, restart count climbing | Crash loop faster than the 10-second back-off reset (part C2) |
| `running`, `unhealthy`, restart count 0 | Working as designed: Docker does not act on health |
| `Up`, no healthcheck, requests time out | Part A. Nothing was ever checking |

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| No `HEALTHCHECK` at all | A wedged service stays in the load balancer indefinitely | Liveness check on an endpoint that touches nothing external |
| Healthcheck calls the readiness endpoint | Every replica goes unhealthy together during a dependency blip | `/health` for liveness, `/ready` for the load balancer |
| Expecting `restart:` to act on `unhealthy` | An unhealthy container runs forever | Self-exit, an orchestrator, or an autoheal sidecar - and know the cost of each |
| `depends_on: service_healthy` treated as ongoing | Traffic keeps flowing to a service that became unhealthy later | It only gates startup |
| `interval` assumed to include the timeout | Detection takes 40 % longer than planned | `retries x (interval + timeout)` |
| Healthcheck that starts a whole runtime | The check itself causes OOM kills and PID exhaustion | `wget`/`curl`, or a static binary |
| `CMD sh -c "node app.js"` | 137 on every stop, deploys 10 s slower, no shutdown logs | Exec form: `CMD ["node", "app.js"]` |
| `init: true` added to "fix" signals | Clients get connection resets instead of a slow stop | Fix the entrypoint; keep `init: true` for reaping |
| `stop_grace_period` shorter than the drain | SIGKILL during shutdown; cleanup code never runs | Longer than the app's own shutdown timeout |
| Alerting on restart count value | A container restarting every 12 s is missed for weeks | Alert on the restart *rate* |
