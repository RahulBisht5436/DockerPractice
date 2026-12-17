# Exercise 1 - Explanation

## The full run

```
== A. the base stack ==
== who is the API running as ==
  uid=1000 gid=1000
  CapEff:	0000000000000000
  NoNewPrivs:	0
== attacker actions from inside the API container ==
  1. modify the application code (/app/src/api.js)           blocked
  2. plant a file in the home directory                      ALLOWED
  3. write a payload to /tmp and execute it                  ALLOWED
  4. reach the internet (download or exfiltrate)             ALLOWED
  5. read the database password from the environment         ALLOWED
  6. (root) add a user to /etc/passwd                        ALLOWED
  7. (root) plant a binary in /usr/local/bin                 ALLOWED
  8. (root) take ownership of a file (CAP_CHOWN)             ALLOWED
  9. (root) read another user's 0600 file (CAP_DAC_OVERRIDE) ALLOWED
  10. (root) create a device node (CAP_MKNOD)                ALLOWED
  11. (root) open a raw packet socket (CAP_NET_RAW)          ALLOWED

== B. the hardened stack ==
api: Up 2 seconds
db: Up 9 seconds (healthy)
proxy: Up 1 second
redis: Up 9 seconds (healthy)
worker: Up 2 seconds
== who is the API running as ==
  uid=1000 gid=1000
  CapEff:	0000000000000000
  NoNewPrivs:	1
== attacker actions from inside the API container ==
  1. modify the application code (/app/src/api.js)           blocked
  2. plant a file in the home directory                      blocked
  3. write a payload to /tmp and execute it                  blocked
  4. reach the internet (download or exfiltrate)             blocked
  5. read the database password from the environment         ALLOWED
  6. (root) add a user to /etc/passwd                        blocked
  7. (root) plant a binary in /usr/local/bin                 blocked
  8. (root) take ownership of a file (CAP_CHOWN)             blocked
  9. (root) read another user's 0600 file (CAP_DAC_OVERRIDE) blocked
  10. (root) create a device node (CAP_MKNOD)                blocked
  11. (root) open a raw packet socket (CAP_NET_RAW)          blocked
  smoke test through the proxy:
    GET /ready -> {"ready":true,"checks":{"postgres":"ok","redis":"ok"}}
    POST /jobs -> {"id":"1","status":"queued","created_at":"2026-12-17T03:54:3...

== C. per-service audit ==
  proxy: user=101:101 readonly=true capdrop=[ALL] secopt=[no-new-privileges:true]
  api: user=node readonly=true capdrop=[ALL] secopt=[no-new-privileges:true]
  worker: user=node readonly=true capdrop=[ALL] secopt=[no-new-privileges:true]
  db: user=70:70 readonly=true capdrop=[ALL] secopt=[no-new-privileges:true]
  redis: user=999:1000 readonly=true capdrop=[ALL] secopt=[no-new-privileges:true]

== D. no-new-privileges and setuid (sudo-demo) ==
  default:                  uid=0(root) gid=0(root) groups=0(root),1(bin),...
  --cap-drop ALL:           sudo: unable to change to root gid: Operation not permitted
  no-new-privileges:        sudo: The "no new privileges" flag is set, which prevents sudo from running as root.
  UID 0 with --cap-drop ALL, writable rootfs:  /etc/passwd written
  UID 0 with --cap-drop ALL, --read-only:      sh: line 0: can't create /etc/passwd: Read-only file system

== E. the Docker socket is root on the host ==
  a container that can only talk to the socket starts a privileged sibling that reads the host's files:
    host /etc/shadow first line: root:<redacted>
    host kernel: 6.6.87.2-microsoft-standard-WSL2
```

**Ten of the eleven attacks succeeded against a stack that a code review would pass.** It uses a
multi-stage, digest-pinned, non-root image from Week 06. Non-root is a floor, not a ceiling.

## Part A - what `USER node` alone bought

Exactly one probe: writing to `/app/src/api.js`. That is ordinary Unix file permission, nothing to do
with containers: the code is copied root-owned and read-only, and the process is UID 1000.

It bought nothing for the other nine, and the reasons are worth separating, because each one is a
different kind of control:

- `/home/node` and `/tmp` are **owned by or writable to the process**, so being non-root is irrelevant.
- Internet egress is a **network** decision, not a file permission.
- `PGPASSWORD` in `/proc/1/environ` is readable by the process that owns the process - which is this
  one. No file permission will ever fix that; exercise 4 does, by not putting it there.
- Probes 6 to 11 run as UID 0 on purpose, simulating an attacker who has escalated. The whole point
  of defence in depth is that your controls still hold after the first one fails.

**Why drop capabilities when `CapEff` is already all zeros?** Because `CapEff` describes this process
right now, and the thing you are defending against is a *different* process. The container's
**bounding set** is what limits any UID 0 process inside it, and by default Docker grants about
fourteen capabilities. The moment something becomes root - `docker exec -u 0`, a setuid binary, an
application bug that spawns a privileged helper - it picks up that whole set. `cap_drop: [ALL]`
empties the bounding set, so there is nothing left to pick up. Probes 6 to 11 measure exactly that
difference.

## Which control blocked which probe

This mapping is the deliverable. "I added four settings and the attacks stopped" is not understanding.

| Probe | Blocked by | Note |
| --- | --- | --- |
| 1. Modify `/app/src/api.js` | Root-owned `0555` code, non-root process | Already true in the base stack |
| 2. Plant a file in `/home/node` | `read_only: true` | Nothing writable is left except the declared `tmpfs` |
| 3. Write and execute a payload in `/tmp` | `tmpfs` with `noexec` | The *write* still succeeds; the `exec` is what fails |
| 4. Reach the internet | `networks: !override [back]`, an `internal` network | No egress means no second-stage download and nowhere to exfiltrate |
| 5. Read `PGPASSWORD` from `/proc/1/environ` | **Nothing here.** Exercise 4 | Environment variables are readable by the process that holds them |
| 6. Append to `/etc/passwd` as root | `read_only: true` - **not** `cap_drop` | Root writing a root-owned file needs no capability at all |
| 7. Plant a binary in `/usr/local/bin` | `read_only: true` | Same reason as 6 |
| 8. `chown` a file | `cap_drop: [ALL]` (CAP_CHOWN) | |
| 9. Read another user's `0600` file as root | `cap_drop: [ALL]` (CAP_DAC_OVERRIDE) | The capability that makes "root reads everything" true |
| 10. `mknod` | `cap_drop: [ALL]` (CAP_MKNOD) | A device node is a route to raw disk |
| 11. `arping` (raw AF_PACKET socket) | `cap_drop: [ALL]` (CAP_NET_RAW) | ARP spoofing on the container network |

Two rows in that table are the exercise's real lesson.

**Row 6 and 7: a read-only root filesystem does work that dropped capabilities cannot.** Part D proves
it directly. UID 0 with `--cap-drop ALL` and a writable root filesystem still wrote `/etc/passwd`,
because the discretionary access check passes on ownership alone, and capabilities are only consulted
when that check *fails*. Add `--read-only` and the same command gets `Read-only file system`. Anyone
who says "we dropped all capabilities, so root in the container is harmless" has not tried this.

**Row 3: `noexec` is a separate control from read-only.** The application genuinely needs scratch
space, so `/tmp` must be writable. Mount it as `tmpfs` with `noexec,nosuid,nodev` and a size, and it
stays usable for temporary files while refusing to be a staging area for a downloaded payload. The
size cap matters too: an unbounded `tmpfs` is memory, and filling it is a denial of service against
the host, not just the container.

## Two probes that do *not* behave the way the manual pages suggest

`attack.sh` deliberately does not use `ping` to test `CAP_NET_RAW`, and does not test
`CAP_NET_BIND_SERVICE` by binding port 80, because on this engine neither needs a capability:

```
ping_group_range:           0	2147483647
ip_unprivileged_port_start: 0
```

Docker sets both sysctls. `ping_group_range` covering every GID means `ping` uses an unprivileged
ICMP socket, so a successful `ping` proves nothing about capabilities. `ip_unprivileged_port_start=0`
means any user can bind port 80, so `CAP_NET_BIND_SERVICE` is not needed in a container even though
every tutorial says it is. `arping` opens an `AF_PACKET` socket, which has no such escape hatch, and
is also the primitive behind actual ARP spoofing - a better test and a more honest threat.

## Why every service needed a different change

`read_only`, `cap_drop` and `no-new-privileges` are identical for all six services (the `&hardened`
anchor). The per-service work was finding **who each image expects to be** and **what it must write**.

| Service | User | Writable paths it needs |
| --- | --- | --- |
| api, worker, migrate | `node` (1000), already in the image | `/tmp` only |
| proxy (nginx) | `101:101` | `/var/cache/nginx`, `/run` (the PID file), `/tmp` |
| db (postgres, Alpine) | `70:70` | `/var/run/postgresql` (the Unix socket), `/tmp`; data is the named volume |
| redis | `999:1000` | `/data`, which is the named volume |

The `tmpfs` entries for nginx and Postgres carry `uid=`/`gid=` options, because a `tmpfs` is created
root-owned by default and these processes are no longer root.

**Why `user:` at all, when these images already drop privileges themselves?** Because the way they do
it is incompatible with an empty capability set. The official Postgres, Redis and nginx entrypoints
start as root so that they can `chown` state and then `setuid` to their service account - which needs
`CAP_CHOWN`, `CAP_SETUID`, `CAP_SETGID`, `CAP_FOWNER`. With `cap_drop: [ALL]` the drop fails and the
container dies on startup. Starting the process *as* the unprivileged user needs no capability,
because no transition happens. This is the general pattern: hardening fails when a container starts
root and descends, and works when it never has privilege to give up.

The one thing you must check when you do this is the data directory. Postgres on a fresh volume is
fine, because the volume is created from the image's directory and inherits UID 70. An **existing**
volume written by a root-started Postgres will not be readable, and the fix is a one-time `chown`,
not reverting to root.

## `no-new-privileges` and the setuid problem

The `sudo-demo` image declares `USER appuser`. By a checklist audit it "runs as non-root". It also
ships `sudo`, which is setuid root, so `sudo id` returns `uid=0(root)`. The claim was worthless.

The two controls stop it by different mechanisms, which is why the error messages differ:

- `--cap-drop ALL` - the setuid transition itself still happens, but the resulting root process has an
  empty bounding set, so `sudo`'s own `setgid` fails: `unable to change to root gid`. Privilege was
  escalated and then found to be empty.
- `--security-opt no-new-privileges:true` - sets the kernel's `no_new_privs` bit, so `execve` can
  never grant more privilege than the caller had. `sudo` detects the bit and refuses up front. The
  escalation never happens.

`no_new_privs` is inherited by every descendant process and cannot be unset. It costs nothing, and it
also neutralises file capabilities, not just setuid bits. Set it everywhere.

## The Docker socket is root on the host

The container in part E had no privileges, no mounts of host data, and no capabilities beyond the
default - only `/var/run/docker.sock`. It read the first line of the host's `/etc/shadow`.

It did not escape anything. It asked the daemon, politely, to start a *second* container with
`-v /:/host`, and the daemon - which runs as root - did as it was told. The socket is not a logging
endpoint; it is a root-equivalent API. `--cap-drop ALL`, `read_only` and non-root on a container that
mounts the socket are decoration.

**"A vendor's monitoring agent needs `/var/run/docker.sock`. What am I agreeing to?"** You are
granting that vendor's code, and anyone who compromises their supply chain, root on the host: it can
read every file and secret on the machine, start privileged containers, read the environment and
filesystem of every other container, and leave a container that restarts after a reboot. Treat it
exactly as you would treat handing over a root SSH key, and audit it on those terms. If you still need
it, reduce it rather than accept it:

- **Rootless Docker** - the daemon runs as your user, so the socket grants that user, not root. It
  does not make the socket safe; it bounds the damage.
- **A socket proxy** (for example `tecnativa/docker-socket-proxy`) in front of it, allowing
  `GET /containers/json` and denying `POST /containers/create`. Most agents only read.
- **No socket at all** - have the agent scrape an endpoint you publish, or read the engine's metrics,
  instead of inverting the trust relationship.

## What is still wrong after this exercise

Probe 5. The password is in `PGPASSWORD`, so it is in `docker inspect`, in `/proc/1/environ`, in the
environment of every child process, and in a crash dump. No filesystem or capability control touches
it, because nothing is being violated: the process is reading its own configuration. Exercise 4 fixes
it by delivering the password as a file.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `read_only: true` with no `tmpfs` | Container starts, then fails on the first write, often minutes later | Find the writable paths first; declare each one |
| `cap_drop: [ALL]` on an image that starts as root | `chown: Operation not permitted`, container exits at startup | Start as the service's own UID, so no privilege drop is needed |
| Treating `cap_drop: [ALL]` as equivalent to read-only | Root in the container still rewrites `/etc/passwd` and binaries | Both, always: capabilities and `read_only` cover different attacks |
| `tmpfs: /tmp` with no options | A writable, executable, unbounded staging area | `rw,noexec,nosuid,nodev,size=16m` |
| Testing `CAP_NET_RAW` with `ping` | "Capabilities are not dropped" - a false alarm | Use `arping`; Docker's `ping_group_range` makes `ping` unprivileged |
| Hardening the app and not the data stores | The database is the thing worth stealing, and it runs as root | Same controls on `db` and `redis`; they need the most care |
| Mounting `docker.sock` into a hardened container | Every other control is bypassable | Socket proxy, rootless, or do not mount it |
| `USER` in the Dockerfile treated as the whole answer | Passes audit, fails exercise 1's probes 2 to 11 | `USER` is the floor; the runtime flags are the building |
