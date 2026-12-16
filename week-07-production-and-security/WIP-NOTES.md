# Weeks 07 and 08 - work in progress (delete this file when both weeks are finished)

Branch: `feat/docker-course-weeks-07-08`. Last updated 2026-12-16.

## Environment used for the measurements

Docker Desktop, WSL 2 backend, containerd image store, Docker Engine 29.4.3, Compose v5.1.4,
buildx v0.33, Windows 11, 20 CPUs, 8 GB VM. `node:24-alpine` digest at the time:
`sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f` (it moved from Week 06's
`c20202e3...` in 8 days, which is worth a sentence in the concepts file).

The host ran out of Windows commit memory several times during the session. If a script reports
`spawn ENOMEM`, `paging file is too small`, or a Go `fatal error` from the Docker CLI, free memory and
rerun; those results are not valid. When a tool call reports "Aborted", the script may still be running
in the background: check `Get-CimInstance Win32_Process -Filter "Name='bash.exe'"` before rerunning, or
two copies will tear down each other's containers.

The Write tool saves CRLF. `.gitattributes` fixes `*.sh`/`*.js` on commit, but for local runs convert
first (for example `find week-07-production-and-security -type f -exec sed -i 's/\r$//' {} +` in Git Bash).

## Week 07 status

| Item | Status |
| --- | --- |
| `exercises/app/` (week07-jobs: `PGPASSWORD_FILE`, `/slow`, SIGUSR2 wedge, `load.js`, `memhog.js`, `spawn-many.js`, `healthcheck.js`, digest-pinned Dockerfile with no npm) | Done, builds and runs (63.9 MB) |
| `exercises/stack/` (base stack, port 18700, project `week07`) | Done |
| `exercises/README.md` (all five exercises) | Done |
| Exercise scripts: `attack.sh`, `sudo-demo/`, `measure-usage.sh`, `oom-lab.sh`, `log-flood.sh`, `throttle-check.sh`, `watch.sh`, `shutdown-under-load.sh`, `find-secret.sh`, `triage-template.md` | Done; `find-secret.sh` not yet run |
| Solution 1: `compose.hardened.yaml`, `commands.sh`, real output in `output.txt` | Measured. **TODO: `explanation.md`** |
| Solution 2: `compose.limits.yaml`, `commands.sh`, real output in `output.txt` (+ section H below) | Measured. **TODO: `explanation.md`** |
| Solution 3: `compose.health.yaml`, `compose.wrapper*.yaml`, `compose.short-grace.yaml`, `commands.sh`, real output in `output.txt` | Measured. **TODO: `explanation.md`** |
| Solution 4: secrets (`compose.secrets.yaml` with `secrets:`, `POSTGRES_PASSWORD_FILE`, `PGPASSWORD_FILE`, `!reset` on the env vars; run `find-secret.sh` before and after; check `/run/secrets` owner and mode for UID 1000; password rotation needs `ALTER USER`) | **TODO: write and measure** |
| Solution 5: scan + SBOM + triage (Trivy 0.77.0 via saved tarball, `w6-trivy-cache` volume; CycloneDX SBOM; `trivy sbom`; buildx `--sbom=true`; `.trivyignore.yaml` with `statement` and `expired_at`; `trivy config`) | **TODO: write and measure** |
| `solutions/README.md` with a headline-results table | TODO |
| `README.md`, `01-concepts.md`, `02-resources.md`, `03-cheatsheet.md`, `interview-questions.md` | TODO |

The `output.txt` files are raw captures. Fold them into each `explanation.md` (the Week 06 style:
"The full run" block, then root causes, then a common-mistakes table) and delete them before merging.

### Exercise 2 section H (run separately; not in `output.txt`)

On the limits stack with 30,532 rows in `jobs`, `GET /jobs?limit=100` at concurrency 20 for 10 s:

```
db at cpus=1.0:  rps=362.8 p99=94.6 ms; api throttled 0 of 104 periods; db throttled 100 of 133 (75%), 34.9 s
db at cpus=2.0:  rps=748.4 p99=58.2 ms; api throttled 1 of 104 periods; db throttled 99 of 133 (74%), 17.9 s
```

Lesson: the DB CPU limit was the bottleneck, and the root cause is a `count(*) ... GROUP BY status` on
every request over a growing table; the limit exposed an inefficiency.

### Key findings to teach (all measured)

- Exercise 1: base stack allowed 10 of 11 attacks (only "modify /app/src" was blocked, by file
  ownership). Hardened: all blocked except reading `PGPASSWORD` from `/proc/1/environ` (fixed by ex. 4).
  Ping needs no capability because Docker sets `net.ipv4.ping_group_range=0 2147483647`; `arping`
  (AF_PACKET) is the real `CAP_NET_RAW` test. `ip_unprivileged_port_start=0`, so low ports need no
  `NET_BIND_SERVICE`. Root with `--cap-drop ALL` can still write root-owned `/etc/passwd`; only
  `--read-only` stops it. `sudo` with `--cap-drop ALL`: "unable to change to root gid"; with
  no-new-privileges: sudo refuses. Socket demo read the VM's `/etc/shadow`.
  Postgres 70:70, Redis 999:1000, nginx 101:101 with tmpfs for `/var/cache/nginx` and `/run`.
- Exercise 2: API peak 56 MiB, worker 24 MiB, db 55 MiB, proxy 15 MiB with **21 processes**
  (`worker_processes auto` counts 20 host CPUs). `--memory` alone allows equal swap (case 1 got to
  224 MB before dying). Node's heap ceiling is 259 MB for any limit up to 512 MB (then ~55% of the
  limit), so small containers get kernel OOM kills (137) instead of a V8 error; with
  `--max-old-space-size=64` the V8 fatal error gave **exit 139, OOMKilled=false**. An OOM kill of a
  non-PID-1 process left the container **running with OOMKilled=true and 0 restarts**
  (`memory.events` showed `oom_kill 1`). PID limit 32: Node used 7 tasks, 25 of 100 children started,
  rest EAGAIN. Logs: json-file default kept all 20 MB; `max-size=1m,max-file=3` kept 1.8 MB;
  `local` default (20 MB x 5) kept all 20 MB.
- Exercise 3: wedged API = `Up`, `running`, 0 restarts, requests time out. Healthcheck
  (5 s / 2 s / 3 retries) detected it 22.2 s after the wedge (predicted 16 to 21 s; each failing cycle
  took ~7.2 s). Docker never restarted the unhealthy container. During a db outage `/health` stayed
  200 and `/ready` returned 503, no restarts. Restart back-off roughly doubles (0.2, 0.4, 0.5, 1.0,
  1.7, 3.4 s) and resets after 10 s of uptime, so a service crashing every 12 s restarts forever with
  ~0.3 s back-off. Shutdown with 20 in-flight 3 s requests: exec form 2.4 s, exit 0, 20 x 200;
  `sh -c` wrapper 13.4 s, exit 137, 20 x 200, nothing logged; **wrapper + `init: true` 1.2 s,
  exit 143, 20 x ECONNRESET** (tini forwards SIGTERM to `sh`, which dies; the container ends and node
  is killed mid-request); wrapper + 2 s grace: 3.2 s, exit 137.

## Week 08 status

Nothing written yet. Plan (from `COURSE-PLAN.md`): pipeline workflow (hadolint, build, test against
the image, Trivy gate, push to GHCR) kept under `week-08-.../` rather than `.github/workflows/` so it
does not run on this repo; CI cache measured locally with a `docker-container` builder and a
`registry:3` cache (cold, warm, after `buildx prune` to simulate a fresh runner); SBOM and provenance
attestations, cosign key-pair signing against a local registry, verification and a tampered-image
failure (keyless signing documented, needs GitHub OIDC); deploy by digest and roll back with Compose;
capstone rubric (one row per week) plus a `verify.sh` that checks each row automatically, built on the
Week 07 overrides (hardened + limits + health + secrets).

## Finally

Update the root `README.md`, `COURSE-PLAN.md` status rows, and the "Next" link at the bottom of
`week-06-advanced-builds/README.md`.
