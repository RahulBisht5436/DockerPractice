# Week 07 Solutions

Each folder holds a `commands.sh` that reproduces the exercise end to end, an `explanation.md` with the
reasoning, the real output and the usual mistakes, and the Compose overrides the exercise asked for.

**All output in these solutions is real**, captured on Docker Desktop with the WSL 2 backend and the
containerd image store (Docker Engine 29.1.3, buildx v0.30.1, kernel 6.6.87.2-microsoft-standard-WSL2,
Windows 11, 12 CPUs, 15.5 GiB available to the VM) on 2026-12-17. Vulnerability counts come from
Trivy 0.77.0 and will be different on the day you run them. Throughput and timing numbers depend on
your machine; compare ratios and shapes, not absolute values.

## Contents

| Folder | Exercise | Solution files |
| --- | --- | --- |
| [exercise-01/](exercise-01/) | Harden the stack: non-root, capabilities, read-only rootfs, the socket | `compose.hardened.yaml` |
| [exercise-02/](exercise-02/) | Size the limits: memory, CPU, PIDs, logs, and four ways to OOM | `compose.limits.yaml`, `compose.no-heap-cap.yaml`, `nginx.conf` |
| [exercise-03/](exercise-03/) | Health checks, restart policies and graceful shutdown | `compose.health.yaml`, `compose.wrapper.yaml`, `compose.wrapper-init.yaml`, `compose.short-grace.yaml` |
| [exercise-04/](exercise-04/) | Secrets out of the environment, and rotating one | `compose.secrets.yaml` |
| [exercise-05/](exercise-05/) | Scan, SBOM, attestations and triage | `.trivyignore.yaml`, `triage-note.md`, `sbom/` |

## Headline results, if you only read one thing

| Measurement | Result |
| --- | --- |
| Attacks the Week 06 image stopped on its own (ex. 1) | 1 of 11. `USER node` blocks writing to the app code and nothing else |
| Attacks the hardened stack stopped (ex. 1) | 10 of 11; the last one is the password in the environment, which exercise 4 closes |
| `no-new-privileges` versus `cap_drop: [ALL]` against `sudo` (ex. 1) | Both block it, with different errors - and a root process with no capabilities still rewrote `/etc/passwd` until `read_only` was added |
| A container with only the Docker socket (ex. 1) | Read the host's `/etc/shadow`. Socket access is root on the host |
| Measured peak versus the limit set (ex. 2) | API peaked at 55.8 MiB under load; the limit is 128 MB |
| Node's default heap ceiling versus the container limit (ex. 2) | 259 MB whether the limit is 64 MB, 128 MB, 256 MB or 512 MB - the limit is not read |
| Off-heap OOM versus heap OOM (ex. 2) | Exit 137 `OOMKilled=true` with no log, versus exit 139 and a `FATAL ERROR` V8 wrote first |
| `json-file` with no options (ex. 2) | 20 MB kept and growing; the oldest line was still there. No rotation by default |
| Throughput cost of the sized CPU quotas (ex. 2) | None: 0 throttled periods. The apparent 25% drop was run-to-run noise, proven in four runs |
| Time to detect a wedged API with a 5 s / 2 s / 3-retry check (ex. 3) | 17.9 s, and Docker Engine did nothing about it |
| Liveness versus readiness during a database outage (ex. 3) | `/health` 200 and healthy throughout; `/ready` 503. Restarting would not have helped |
| Restart back-off (ex. 3) | 0.5, 0.4, 0.7, 1.1, 1.9, 3.4 s - and a process that crashes every 12 s never backs off at all |
| `node` as PID 1 versus a `sh -c` wrapper on `docker stop` (ex. 3) | 1.7 s and exit 0 with 20/20 requests served, versus 12.6 s and exit 137 with no shutdown log |
| Where a password in `environment:` ends up (ex. 4) | `docker compose config`, `docker inspect`, `/proc/1/environ`, and every child process |
| The same password as a Compose secret (ex. 4) | Not found in any of them; probe 5 from exercise 1 now blocked, 11 of 11 |
| Rotating the secret file alone (ex. 4) | `migrate` exits 1 with `28P01`, `api` never starts, the proxy returns 502. `initdb` runs once |
| Base image bump, `node:20.18-alpine` to `node:24-alpine` (ex. 5) | 64 findings to 22: all 27 Alpine OS findings gone |
| Deleting npm from the runtime stage (ex. 5) | 22 to 0. Multi-stage is not enough; the base image installs npm |
| Is Node.js in the SBOM? (ex. 5) | No. It is not installed by a package manager, so no analyser lists it |
| SBOM versus image as a scan input (ex. 5) | Identical counts from an input 134 times smaller |
| Five reasoned suppressions in `.trivyignore.yaml` (ex. 5) | `CRITICAL=4 HIGH=60` to `CRITICAL=2 HIGH=58`, gate still red. A current base image is what turns it green |

## Running the scripts

The scripts are bash. On Windows, run them from Git Bash or WSL. They need internet access for base
images and for exercise 1's egress probe.

Run each one from its own directory, because they resolve the stack with paths relative to themselves:

```bash
cd week-07-production-and-security/solutions/exercise-01
bash commands.sh
```

Exercise 5 takes about three minutes, most of it `docker save` and the attestation build. Exercise 2
is the longest: it runs four load tests twice over, four OOM scenarios, and a log-rotation test that
writes 20 MB. Exercise 3 spends 75 s watching a crash loop that deliberately does not back off.

Each script removes the containers, volumes, registry and builder it created. Exercise 5 keeps the
images so you can re-scan them; remove them with
`docker image rm $(docker image ls -q 'week0[67]-*')`.

## A note on reproducing exercise 1 and exercise 4

Both scripts tear the stack down with `down -v` before bringing the hardened version up. That is not
tidiness. The `pgdata` volume is written by Postgres running as root in the base stack and as UID 70
in the hardened one, and reusing it makes the hardened stack fail to start - which, if the script did
not report failed `up` output, would look exactly like every attack probe being blocked.
