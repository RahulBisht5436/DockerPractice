# Week 07 Interview Questions - Production Readiness and Security

---

## Level 1 - Junior and mid-level

### Q1. Why should a container not run as root?

**Short answer**: Container UID 0 is host UID 0 unless user namespaces are enabled, so a process that
escapes the container, or writes to a bind mount, does so as root on the host.

**Deeper explanation**: Running as root also means the process starts with Docker's default set of
about fourteen capabilities, so it can chown any file, bypass permission checks and create device
nodes. Set `USER` in the Dockerfile and a numeric `user:` in Compose - numeric, because `user:`
does not consult the image's `/etc/passwd` and `user: "nobody"` fails on an image without that entry.

**Follow-ups**: "What does non-root *not* protect against?" (Measured in exercise 1: of eleven
attacker actions, `USER node` stopped exactly one - overwriting the application's own source, which
is ordinary file permissions. It did not stop writing to `/tmp` or `/home/node`, executing a dropped
payload, reaching the internet, or reading the password out of `/proc/1/environ`.)

---

### Q2. What does `read_only: true` do, and what breaks?

**Short answer**: Mounts the container's root filesystem read-only. Volumes and bind mounts into it
keep their own mount options, so a database's data directory still works.

**Deeper explanation**: What breaks is anything that writes outside a volume: temp files, PID files,
sockets, caches, and entrypoints that rewrite a config file. Give each one an explicit `tmpfs`.
Measured this week: Node needs `/tmp`; nginx needs `/var/cache/nginx` and `/var/run`; Postgres needs
`/var/run/postgresql` and `/tmp` on top of its volume.

**Follow-ups**: "Why add `noexec` to the `tmpfs`?" (So a payload written there cannot be executed.
Without it, a read-only rootfs with a writable `/tmp` is still a working launcher. It does not stop
an attacker using an interpreter already in the image.)

---

### Q3. What is exit code 137?

**Short answer**: `128 + 9` - the process was killed by SIGKILL. Most often the kernel's OOM killer,
but also `docker kill` or a `docker stop` whose grace period expired.

**Deeper explanation**: Check `docker inspect -f '{{.State.OOMKilled}}'`. SIGKILL cannot be handled,
so the process writes nothing before dying - **exit 137 with no log line is the signature of an
external kill**. Compare exit 139 (`128 + 11`), where Node hit its own `--max-old-space-size` ceiling
and printed `FATAL ERROR: Reached heap limit` first. The second is far easier to debug, which is a
reason to set the flag.

**Follow-ups**: "Can `OOMKilled` be true while the container is still running?" (Yes - if a *child*
process was killed rather than PID 1. The container stays up and partly broken. `memory.events` in
the cgroup records the kill count.)

---

### Q4. What is the difference between a liveness and a readiness check?

**Short answer**: Liveness asks "is this process still working?"; readiness asks "should it receive
traffic right now?". Restarting fixes the first and makes the second worse.

**Deeper explanation**: A dependency being down is a readiness failure. Exercise 3 stopped the
database under a running API: `/health` returned 200 and the container stayed `healthy`, while
`/ready` returned 503 for the whole outage and recovered on its own with `restarts=0`. Had the
container's health check pointed at `/ready`, an orchestrator would have restarted the API in a loop
for a fault in a different service, losing warm caches and in-flight work.

**Follow-ups**: "So what should the Docker `HEALTHCHECK` point at?" (The liveness endpoint. The load
balancer reads readiness.)

---

### Q5. What is a restart policy, and which would you choose?

**Short answer**: `no`, `on-failure[:N]`, `always` or `unless-stopped`. `unless-stopped` is the usual
default for a service: it survives a reboot but respects an operator who deliberately stopped it.

**Deeper explanation**: Docker backs off exponentially from 100 ms. Measured gaps for a container
exiting immediately: 0.5, 0.4, 0.7, 1.1, 1.9, 3.4 s.

**Follow-ups**: "Does a restart policy restart an `unhealthy` container?" (No. Docker Engine takes no
action on health status at all. `restart:` responds to the container exiting. This surprises almost
everyone.)

---

### Q6. Why not put a database password in `environment:`?

**Short answer**: It is visible in `docker compose config`, `docker inspect`, `/proc/1/environ`, and
the environment of every child process.

**Deeper explanation**: `docker inspect` is not a privileged view - anyone in the `docker` group can
run it, and the value is also in the container's stored configuration, so even an image that unsets
the variable at startup (as the official Postgres entrypoint does) does not hide it. Use a file:
Compose `secrets:` mounts one read-only at `/run/secrets/<name>`, and most official images support a
`*_FILE` variable to read it.

**Follow-ups**: "What does a Compose secret actually do?" (It is a read-only bind mount of a host
file. No encryption, no audit, no rotation. Its value is that it makes adopting a real secret manager
a configuration change rather than a rewrite.)

---

### Q7. Does Docker rotate container logs?

**Short answer**: Not with the default `json-file` driver unless you configure `max-size` and
`max-file`.

**Deeper explanation**: Measured this week: an unconfigured `json-file` kept 20 MB and the oldest
line was still present; with `max-size=1m max-file=3` it kept 1.8 MB. A full disk takes down every
container on the host, not just the chatty one. The `local` driver is a better default - compressed,
faster, and 20 MB × 5 out of the box - at the cost of only `docker logs` being able to read it. Set
it in `daemon.json` so new containers inherit it.

---

## Level 2 - Senior

### Q8. A container runs as a non-root user and `CapEff` is all zeros. Why still set `cap_drop: [ALL]`?

**Short answer**: Because `CapEff` describes that process now, and the control exists for a
*different* process. `cap_drop` shrinks the container's **bounding set**, which caps what any process
in the container can ever hold.

**Deeper explanation**: If an attacker reaches a setuid binary, or the application spawns a helper,
or a bug lets them become UID 0, the bounding set is what stops them picking up the default
fourteen capabilities. That is why exercise 1's later probes deliberately run as UID 0: defence in
depth means your controls still hold after the first one fails.

**Follow-ups**: "Is `no-new-privileges` the same thing?" (No. Dropping capabilities removes the
powers; `no-new-privileges` removes the *transition*, making `execve` refuse to grant more privilege
than the caller had, which disables setuid binaries. Both block `sudo`, with different errors. Set
both.)

---

### Q9. A process runs as UID 0 with every capability dropped. Can it modify `/etc/passwd`?

**Short answer**: Yes, unless the root filesystem is read-only. Writing a file you own requires no
capability.

**Deeper explanation**: Measured directly in exercise 1 - `--cap-drop ALL` alone let a root process
append to `/etc/passwd`; adding `--read-only` produced `Read-only file system`. Capabilities govern
privileged *operations*, not ordinary discretionary access control. This is the clearest argument for
layering: each control covers a different class of action, and none of them is "hardening".

---

### Q10. What are you agreeing to when a vendor's monitoring agent asks for `/var/run/docker.sock`?

**Short answer**: Root on the host, for that vendor and for anything that compromises the agent.

**Deeper explanation**: The daemon runs as root and exposes its whole API on that socket. Anything
that can talk to it can start a container with `-v /:/host` and read or write any file - exercise 1
does precisely that and prints the host's `/etc/shadow`. There is no exploit involved; it is the API
working correctly. No amount of `cap_drop`, `read_only` or non-root **on the agent's container**
changes it.

**Follow-ups**: "What would you offer instead?" (In order: don't mount it - most agents have a
`/proc` and cgroup mode. Then a socket proxy allowing only the endpoints they need, which turns "root
on the host" into "can list containers". Then rootless Docker, where the socket is root inside a user
namespace mapped to one unprivileged host user, at the cost of low ports and some storage drivers.)

---

### Q11. You set `--memory 512m` on a Node service and it is still OOM-killed with no error. Why?

**Short answer**: Node does not read the container's memory limit. Below roughly 512 MB its default
heap ceiling is a constant 259 MB, so the process believes it may use more JavaScript heap than the
container has in total.

**Deeper explanation**: Measured across five limits - 64 MB, 128 MB, 256 MB and 512 MB all produced a
259 MB V8 ceiling; 1 GB produced 560 MB and 2 GB produced 1120 MB. Set
`NODE_OPTIONS=--max-old-space-size=<about half the limit>`. Then the runtime hits its own ceiling
first and dies with exit 139 and a `FATAL ERROR: Reached heap limit` message, instead of being
SIGKILLed silently at exit 137. The JVM's equivalent is `-XX:MaxRAMPercentage`; Postgres needs
`shared_buffers`, `work_mem` and a raised `shm_size`.

**Follow-ups**: "Anything else about `--memory`?" (`--memory-swap` defaults to **twice** `--memory`,
so the limit you set is not the limit that applies. Set them equal to disable swap.)

---

### Q12. How long does your health check take to notice a failure, and what happens then?

**Short answer**: Roughly `retries × (interval + timeout)`. With `5s`/`2s`/`3` that is about 21
seconds, and measured at 17.9 s. What happens then, in plain Docker, is **nothing**.

**Deeper explanation**: An `unhealthy` container keeps running, keeps its network alias and keeps
receiving traffic. The status is used by `depends_on: service_healthy` (startup ordering only),
`docker compose up --wait`, your monitoring, and orchestrators - Swarm reschedules, Kubernetes
restarts on liveness failure and removes the pod from the Service endpoints on readiness failure.
`start_period` lets a slow starter boot without counting failures; `start_interval` polls faster
during that window.

**Follow-ups**: "What makes a bad health check?" (One that calls the database, so a dependency outage
restarts you. One that needs a tool the image would not otherwise ship - adding `curl` for a health
check also gives an attacker `curl`. One whose `timeout` exceeds its `interval`, so checks overlap.)

---

### Q13. A service restarts six times in 75 seconds and the back-off never kicks in. Why?

**Short answer**: The back-off resets after about 10 seconds of successful uptime, and this process
runs longer than that before crashing. Every crash looks like a first crash.

**Deeper explanation**: Measured with a process that crashes after 12 s under `restart: always` - six
restarts in 75 s, each after about 0.4 s. This is the shape of a slow memory leak or a connection
pool that exhausts under load, and it is invisible in `docker ps`, which shows `Up 8 seconds` every
time you look. Alert on `RestartCount`, not uptime.

---

### Q14. `docker stop` on your API takes the full grace period and exits 137, even though the app has a SIGTERM handler. What is wrong?

**Short answer**: PID 1 is a shell, not the application. The entrypoint is in shell form, or wrapped
in `sh -c`.

**Deeper explanation**: The kernel does not apply default signal actions to PID 1, so a shell with no
SIGTERM handler simply ignores the signal and never forwards it. Measured: `CMD ["node", "src/api.js"]`
stopped in 1.7 s with exit 0 and served all 20 in-flight requests; the same thing under
`sh -c "node src/api.js"` sat for the full 12 s grace period and was SIGKILLed with exit 137 and no
shutdown log. Use the exec form, or `sh -c 'exec node ...'` if you need a shell.

**Follow-ups**: "Does `init: true` fix it?" (No, and this is worth knowing. `tini` becomes PID 1 and
*does* forward SIGTERM to the shell - which still has no handler, but is no longer PID 1, so the
kernel's default action kills it immediately. Measured: 0.7 s, exit 143, and all 20 clients got
ECONNRESET. Faster and worse. `init: true` solves zombie reaping and signal forwarding, not a missing
handler.)

---

### Q15. You changed the password in the secret file and restarted. The database still rejects it. Why?

**Short answer**: `initdb` runs once, on an empty data directory. The file only ever set the
*initial* password; after that it sets what the clients send.

**Deeper explanation**: Measured in exercise 4: `migrate` exited 1 with SQLSTATE `28P01`, `api` never
left `created` because `depends_on` gated it, and the proxy returned 502 - an outage two services
away from the change. Rotate both sides: `ALTER ROLE app WITH PASSWORD '...'` and then the file.

**Follow-ups**: "Anything else that bites when moving to file-based secrets?" (The trailing newline:
`echo pass > file` writes 25 bytes for a 24-character password, and a client that reads it verbatim
gets `28P01` with a password that looks perfect in every log. And in Compose, `uid`/`gid`/`mode` on a
secret are Swarm-only and silently ignored.)

---

### Q16. Throughput dropped 25% after you applied CPU limits. Is the limit responsible?

**Short answer**: Check `nr_throttled` in `cpu.stat` before answering. If it is zero, the quota was
never reached and cannot have cost anything.

**Deeper explanation**: This happened in exercise 2 and the answer was no. Four runs - as sized, with
the quota removed, with it restored, and with the heap ceiling removed too - all gave 17.2-17.5k rps
with **0 of 104 throttled periods**. It was run-to-run variance. For contrast, deliberately lowering
to `cpus: 1.0` dropped 839 rps to 569 with the database throttled in 99 of 123 periods and 10 seconds
of accumulated throttling. **Change one thing, measure, change it back, measure again** - a single
before-and-after pair cannot separate an effect from noise.

**Follow-ups**: "Anything about CPU limits specific to containers?" (Programs that autotune from the
host CPU count do not see your quota. nginx's `worker_processes auto` started 12 workers inside a
container allowed half a CPU. Same for `GOMAXPROCS` and most thread pools.)

---

## Level 3 - Architect and staff

### Q17. "We have zero critical vulnerabilities" - what questions do you ask?

**Short answer**: Which scanner, which database, when, against which images, with which filters, and
what is in the ignore file.

**Deeper explanation**: Zero is cheap to manufacture. An ignore file with no expiries produces it; so
does scanning a `scratch` image, which has no package database for a scanner to read at all.
Conversely a high count can be meaningless - exercise 5's worst image had 64 findings, 37 of them in
npm's bundled dependencies in an image that never runs npm. The honest questions are about
reachability and about who owns each decision.

Two measured facts to bring: **`--ignore-unfixed` changed nothing**, so "most of these are
unfixable" was simply false here; and **size is not a security metric** - the 48.6 MB image had 64
findings and the 63.9 MB one had none.

---

### Q18. Design a vulnerability-gating policy for CI that engineers will not route around.

**Short answer**: Gate on severity plus reachability plus a documented exception path with expiries,
and make the common fix cheaper than the exception.

**Deeper explanation**: The parts that make it work:

- Fail on CRITICAL and on HIGH **with a fix available**; report the rest.
- Exceptions go in a reviewed file with a `statement` and a mandatory `expired_at`, one entry per
  CVE. No wildcards - the friction is the feature, because you cannot suppress a class of findings
  without reading them. A script that generates the ignore file from scan output defeats the whole
  mechanism.
- Scope each entry with `paths`, so an excuse written for npm's bundled `tar` does not silence an
  application dependency on `tar` added next year.
- Automate the fix that usually works: base image bumps by bot, so the cheapest path is a merge
  rather than an exception.
- Store an SBOM per release so that "which of our 300 releases shipped this?" is a one-minute query
  rather than 300 registry pulls.

Be honest about what the gate buys. In exercise 5, five carefully-reasoned suppressions moved the
count from `CRITICAL=4 HIGH=60` to `CRITICAL=2 HIGH=58` and the gate still failed - correctly, since
the remaining findings were reachable OpenSSL and musl issues. **An ignore file keeps a backlog
legible; it is not a way to get to green.** A current base image is.

---

### Q19. What can an image scanner not tell you?

**Short answer**: Whether anything is reachable, whether your own code is vulnerable, and - for
anything not installed by a package manager - whether it is even there.

**Deeper explanation**: The sharpest example from this week: **Node.js is not in the SBOM.** Scanners
find packages by asking package managers what they installed, and the official `node` images unpack a
release tarball into `/usr/local` rather than installing through `apk`. Trivy's CycloneDX SBOM for
the hardened image listed 56 components - 55 libraries and 19 Alpine packages among them - and no
entry for the runtime that parses every HTTP request. A supply-chain process built on SBOM scanning
structurally cannot see it.

Also missing: business logic flaws, misconfiguration outside the image, secrets in environment
variables, and anything in a layer the scanner cannot attribute. And `trivy config` on this week's
directory reported `0 misconfigurations` having parsed exactly two Dockerfiles, because **it has no
Docker Compose parser** - every control in the hardened stack was invisible to it, and deleting all
of them would still print `0`. A config scanner reporting "clean" may simply not be reading your
files.

The mitigation for the Node gap is the provenance attestation, which records the base image digest
that no analyser could see.

---

### Q20. What is the difference between an SBOM you generate and one the builder attests to?

**Short answer**: Who made it and when. A scan-time SBOM is a claim anyone can make about a finished
image, including an attacker describing a tampered one. A build-time attestation is produced by the
builder from the filesystem it assembled, and pushed to the registry with the image.

**Deeper explanation**: BuildKit's `--sbom=true` writes an SPDX document and
`--provenance=mode=max` a SLSA provenance statement; both ride along as a second manifest under the
same tag, with platform `unknown/unknown` and the annotation
`vnd.docker.reference.type: attestation-manifest`, which older tooling skips. Note that BuildKit
emits SPDX while Trivy emits CycloneDX, and the counts differ - 57 packages against 56 components for
the same image. **Never gate CI on cross-tool count equality**; different analysers will never agree.

The provenance is the more useful half. `resolvedDependencies` pins every external input by digest,
including the base image, so months later you can answer "was this built from the base we think?"
without trusting a Dockerfile that may have been edited or a tag that may have been re-pointed.
`builder.id` is empty for a local build and carries the workflow URL in CI - which is where
provenance stops being a record and becomes a claim someone else can check. Signing it, in Week 08,
is what makes the difference load-bearing.

---

### Q21. How would you decide the memory limit for a service you did not write?

**Short answer**: Measure the peak under realistic load, find out whether the runtime reads the
limit, set the runtime's own ceiling below it, then set the container limit with headroom.

**Deeper explanation**: In order:

1. Run it unlimited under production-shaped load and sample `docker stats` or
   `memory.current`. Include the expensive paths, not just the cheap GET.
2. Watch for the allocations load tests miss: a large export, a cache that fills over days, a
   dependency's connection pool growing under reconnect storms.
3. Check whether the runtime autotunes from the host. Node does not read the limit at all; the JVM
   reads it but with a default fraction you may not want; Postgres and Redis need explicit
   configuration (`shared_buffers`, `maxmemory`).
4. Set the runtime ceiling to roughly half the container limit, so the runtime fails with a message
   rather than being SIGKILLed silently.
5. Set `memswap_limit` equal to `mem_limit`.
6. Alert on working set against the limit, and on `memory.events` `oom_kill`, before you are paged by
   a user.

Exercise 2's API peaked at 55.8 MiB and got a 128 MB limit - about 2.3x. The number matters less than
being able to say where it came from.

---

### Q22. Your health check is green, your dashboards are green, and users report errors. What did you build wrong?

**Short answer**: The health check measures the process, not the user's request path.

**Deeper explanation**: Several failure modes, all seen this week in miniature:

- **Liveness used where readiness was needed.** `/health` returned 200 throughout a complete database
  outage, because it only proves the event loop responds.
- **An `unhealthy` container still serving.** Docker Engine does not act on health status, and the
  proxy does not read it either unless you wired it up.
- **A child process OOM-killed while the container stays `running`.** `OOMKilled: true`, exit code 0,
  status `running` - the container is up and partly broken, and uptime monitoring says it is fine.
- **A slow crash loop.** Six restarts in 75 seconds, with `docker ps` showing `Up 8 seconds` every
  time you look.
- **Shutdown dropping requests.** A `sh -c` wrapper means every deploy SIGKILLs the API after the
  grace period; the errors are brief, spread across every rollout, and never reproduce in staging
  where nothing is in flight.

The common thread: each of these is green on the signal being watched and red on the signal that
matters. Measure what the user experiences - request success rate and latency through the front door
- and treat container-level signals as diagnosis rather than as the alert.
