# Week 04 Exercises

Five exercises. The first four each isolate one networking mechanism. Exercise 5 is a **diagnosis**
exercise: a script breaks five services in five different ways, and the deliverable is a written root
cause for each, not just a working service.

Starter material:

- [app/](app/) - `week04-relay`, a service that can be a backend (`/whoami`) or a client (`/upstream`)
  and reports which phase of a network call failed. Read its README first.
- [lab/](lab/) - setup and teardown scripts for exercise 5. **Do not read `setup.sh` or `setup.ps1`
  before you do the exercise**; they contain the answers.

Build the image once before starting:

```bash
cd app
docker build -t week04-relay:1.0 .
```

## Conventions for this week

**Label every network and container you create**, so you can clean up without touching anything else on
your machine:

```bash
docker network create --label course=docker-practice w4net
docker run -d --label course=docker-practice --name be --network w4net week04-relay:1.0
```

**Publish on `127.0.0.1`, and call `127.0.0.1`, not `localhost`.** `-p 127.0.0.1:18080:8080` keeps a
practice service off your LAN. Calling `localhost` can reach a different process listening on IPv6
`::1`; exercise 2 shows this happening.

**Ports.** The examples use ports 18080 to 18099 to avoid common development ports. If one is taken,
pick another.

**The debugging container.** `nicolaka/netshoot:v0.14` has `dig`, `curl`, `ss`, `ip`, `tcpdump` and more.
Two ways to use it:

```bash
docker run --rm --network w4net nicolaka/netshoot:v0.14 dig be          # as another container on w4net
docker run --rm --network container:be nicolaka/netshoot:v0.14 ss -lnt  # inside be's network namespace
```

The second form is how you debug a container whose image has no tools.

**Reading `/upstream` results.** From PowerShell, `curl.exe -s ... | ConvertFrom-Json` gives readable
objects. From bash, pipe to `jq` if you have it, or read the JSON as it is.

---

## Exercise 1 - Names, DNS and the default bridge

**Goal**: Find out why containers on the default bridge cannot find each other by name, what a
user-defined network adds, and what DNS round-robin really does to load balancing.

**Part A - the default bridge**

1. Start a backend `be` and a client `fe` on the **default** network (no `--network` flag). Configure `fe`
   with `UPSTREAM_URL=http://be:8080/whoami` and publish it on `127.0.0.1:18081`.
2. Call `fe`'s `/upstream`. Record the `phase`, the `errorCode` and the `latencyMs`.
3. Read `/etc/resolv.conf` in `fe` (`docker exec fe cat /etc/resolv.conf`). Which resolver is it using?
4. Find `be`'s IP address with `docker inspect`, recreate `fe` with that IP in `UPSTREAM_URL`, and call
   again. What does working by IP and failing by name tell you?

**Part B - a user-defined network**

1. Create a labelled network `w4net`. Recreate both containers on it, using the name `be` again.
2. Call `/upstream`. Then compare `fe`'s `/etc/resolv.conf` with Part A. What is `127.0.0.11`?
3. Run `dig be` from netshoot on `w4net`. Then run `dig be` from netshoot on the default bridge.

**Part C - aliases and round-robin**

1. Start two backends `api-1` and `api-2` on `w4net`, both with `--network-alias api` and different
   `SERVICE_NAME` values.
2. `dig api` from netshoot. How many answers?
3. Start a client with `UPSTREAM_URL=http://api:8080/whoami` and call `/upstream` **20 times**. Tally
   which backend answered.
4. Recreate the client with `UPSTREAM_KEEPALIVE=false` and repeat. Tally again.
5. With keep-alive on again, find the backend the client is pinned to and `docker stop` it. Call 8 more
   times. Then `docker start` it and call 8 more times. Does traffic come back?

**Acceptance criteria**

- A one-sentence root cause for Part A that names the resolver in use and why it cannot know `be`.
- You can explain both tallies in Part C, and why "DNS round-robin" is not load balancing for a client
  with persistent connections.
- You know what happens to the pinned client when its backend goes away, and when it comes back.

**Self-check**

```bash
docker network inspect w4net -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}'
docker exec fe cat /etc/resolv.conf
```

---

## Exercise 2 - Ports: container port, published port, bind address

**Goal**: Separate the three different "ports" and "addresses" that people mix up, and reproduce the
failure each one causes.

**Tasks**

1. Start a backend `be` on `w4net` with `-p 127.0.0.1:18090:8080`. Run `docker port be`.
2. Start a client with `UPSTREAM_URL=http://be:18090/whoami`, the **published** port. Call `/upstream`
   and record the result. Then fix it and record the working configuration.
3. Start a second backend `be-lo` on `w4net` with `BIND_HOST=127.0.0.1`. Point a client at
   `http://be-lo:8080/whoami`. Record the result.
4. Tasks 2 and 3 fail with **the same error code**. Use `ss -lnt` inside each backend's network namespace
   (the `--network container:` form of netshoot) to show that the causes differ.
5. Run `docker run -d -P week04-relay:1.0`, then `docker port` on it. Where did the port come from, and
   which interface is it on? Remove it.
6. Explain the difference between `-p 18091:8080` and `-p 127.0.0.1:18091:8080`. Who can reach each one?
   Check with `docker port`.
7. **The `localhost` trap.** Find out whether anything on your host listens on IPv6 `::1`
   (`Get-NetTCPConnection -State Listen` on Windows, `ss -lnt` on Linux, `lsof -iTCP -sTCP:LISTEN` on macOS).
   If something does, publish a container on `127.0.0.1` at that same port and compare
   `curl http://127.0.0.1:<port>/health` with `curl http://localhost:<port>/health`. If nothing does, read
   the solution.

**Acceptance criteria**

- A three-row table: "container port", "published port", "bind address", each with what it controls and
  who it affects.
- Two different root causes for the same `ECONNREFUSED`, each proved with `ss -lnt`.
- You can say what `EXPOSE` does, and what it does not do.

---

## Exercise 3 - Containers and the host

**Goal**: Reach a service on the host from a container, and know why `localhost` does not work.

**Tasks**

1. Keep `be` from exercise 2 published on `127.0.0.1:18090`. Start a client with
   `UPSTREAM_URL=http://localhost:18090/whoami`. Record the result and explain it.
2. Change the client to `http://host.docker.internal:18090/whoami`. Record the result, then resolve the
   name inside the client with `getent hosts host.docker.internal`.
3. Start the client again with `--add-host=host.docker.internal:host-gateway`. What does `getent` show
   now? On Linux, this flag is what makes task 2 work at all; on Docker Desktop it is already provided.
4. Compare `calledBy` in `be`'s `/whoami` when it is called:
   - directly from a container on `w4net`,
   - via `host.docker.internal` and the published port,
   - from your host with `curl`.

   What does this mean for a backend that logs or rate-limits by client IP?
5. A container calling another container through the host's published port works. Give two reasons not
   to do it.

**Acceptance criteria**

- A root-cause sentence for task 1 that names whose loopback interface `localhost` refers to.
- A note of which mechanism provides `host.docker.internal` on your platform.
- An answer to task 4 with the IPs you saw, and a consequence for logging or rate limiting.

---

## Exercise 4 - Segmentation

**Goal**: Build a small three-tier network where each tier only reaches what it needs, and verify the
isolation rather than assuming it.

Target topology:

```text
host --127.0.0.1:18095--> web  [w4-front]
                          api  [w4-front, w4-back]
                          db   [w4-back, --internal]
```

`web` should reach `api`. `api` should reach `db`. `web` must **not** reach `db`. `db` must not reach the
internet. Use `week04-relay` for all three roles; `db` is just a backend named `db`.

**Tasks**

1. Create the labelled network `w4-front`, and `w4-back` with `--internal`. Start `db` on `w4-back`, and
   `api` on `w4-front`, then connect `api` to `w4-back` with `docker network connect`.
2. Start `web` on `w4-front`, publishing `127.0.0.1:18095`, with `UPSTREAM_URL=http://api:8080/whoami`.
3. Prove each rule with a call and its output:
   - `web` to `api` by name: works;
   - `api` to `db` by name: works (use `--network container:api` netshoot with `curl`);
   - `web` to `db` **by name**: which phase fails?
   - `web` to `db` **by IP**: which phase fails, and after how long?
   - `db` to the internet: which phase fails?
4. Look at `api`'s `/whoami`. How many interfaces does it have, and which network is each one on?
5. **No timeout.** From a netshoot container on `w4-front`, `curl` `db`'s IP with no `-m` flag and time it.
   What does this tell you about client timeouts?
6. Disconnect `api` from `w4-back` while everything is running, and call through `web` again. Reconnect it.
7. Start a container with `--network none` and list its interfaces. What would you use this for?

**Acceptance criteria**

- Every rule in task 3 proved with output, including the failure phases and their latencies.
- An explanation of why the cross-network IP call times out rather than being refused.
- A sentence on what `--internal` blocks and what it does not.

---

## Exercise 5 - The troubleshooting lab (diagnosis)

**Goal**: Diagnose five broken services you did not configure, using only observation.

```bash
cd lab
./setup.sh          # PowerShell: .\setup.ps1
```

Each `labN-web` service should return `"ok": true` from `/upstream` on `127.0.0.1:1820N`. None do.

**Rules**

1. Do not read the setup script until you have finished.
2. For each lab, write down **before** you change anything:
   - the symptom: phase, error code, latency;
   - the evidence: the command whose output proves the cause;
   - the root cause, in one sentence;
   - the fix, as the corrected `docker run` or `docker network` command.
3. Fix it by changing configuration (recreate a container, connect a network). Do not change the image.
4. Verify the fix with `/upstream` returning `"ok": true`.

**Tools you may use**: `docker ps`, `docker inspect`, `docker port`, `docker logs`, `docker exec`,
`docker network ls`/`inspect`/`connect`, and netshoot in either mode.

**Hints, only if stuck for 20 minutes**

- Two labs fail with the same error code for different reasons.
- One lab cannot be called from the host at all. Look at what `docker ps` shows in its `PORTS` column.
- One lab will keep failing for a new reason after you fix it the obvious way, if your machine is offline.

**Acceptance criteria**

- Five symptom, evidence, cause, fix records.
- All five services returning `"ok": true`.
- One general rule you would add to a team's runbook based on this lab.

```bash
./teardown.sh       # PowerShell: .\teardown.ps1
```

---

## Cleanup

Delete only what this week created:

```bash
lab/teardown.sh
docker ps -a --filter label=course=docker-practice           # review first
docker rm -f $(docker ps -aq --filter label=course=docker-practice)
docker network rm $(docker network ls -q --filter label=course=docker-practice)
```

```powershell
docker ps -aq --filter label=course=docker-practice | ForEach-Object { docker rm -f $_ }
docker network ls -q --filter label=course=docker-practice | ForEach-Object { docker network rm $_ }
```

Do **not** use `docker network prune` or `docker system prune` as a shortcut on a machine with other
projects: they remove networks and containers you did not create.
