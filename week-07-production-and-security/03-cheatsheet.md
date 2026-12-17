# Week 07 Cheatsheet - Production Readiness and Security

## Hardening a service

```yaml
services:
  api:
    user: "1000:1000"              # numeric; overrides USER and ignores the image's /etc/passwd
    read_only: true
    cap_drop: [ALL]
    cap_add: [NET_BIND_SERVICE]    # only if you genuinely bind a port below 1024
    security_opt:
      - no-new-privileges:true
    tmpfs:
      - /tmp:rw,noexec,nosuid,nodev,size=16m
```

```bash
docker run --user 1000:1000 --read-only --cap-drop ALL \
  --security-opt no-new-privileges:true \
  --tmpfs /tmp:rw,noexec,nosuid,nodev,size=16m IMG
```

The unprivileged UIDs the common images drop to: nginx `101:101`, Postgres `70:70`,
Redis `999:1000`, Node `1000:1000`.

Paths each one still needs to write under `read_only: true`:

| Service | `tmpfs` or volume |
| --- | --- |
| Node | `/tmp` |
| nginx | `/var/cache/nginx`, `/var/run` |
| Postgres | its data volume, `/var/run/postgresql`, `/tmp` |
| Redis | `/data` (persistence on) or `/tmp` |

## Auditing what is actually applied

```bash
docker inspect -f '{{.Config.User}} ro={{.HostConfig.ReadonlyRootfs}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}}' C
docker exec C grep -E 'CapEff|CapBnd|NoNewPrivs' /proc/1/status
docker exec C id
docker exec C cat /proc/mounts | grep -E 'tmpfs|ro,'
docker compose -f compose.yaml -f compose.hardened.yaml config    # the merged result; read this
```

`CapEff` is this process now. `CapBnd` is the ceiling for any process in the container - that is the
one hardening changes.

## Limits

```yaml
services:
  api:
    mem_limit: 128m
    memswap_limit: 128m      # equal to mem_limit disables swap; the default is 2x
    cpus: 2.0
    pids_limit: 64
    shm_size: 128m           # Postgres parallel queries; Docker's default is 64m
    environment:
      NODE_OPTIONS: --max-old-space-size=64
```

```bash
docker run --memory 128m --memory-swap 128m --cpus 2.0 --pids-limit 64 IMG
docker update --cpus 1 --memory 256m C        # change a running container, for A/B tests
docker stats --no-stream
```

## Reading the evidence from cgroup v2

```bash
docker exec C cat /sys/fs/cgroup/memory.events     # oom_kill N  -> the kernel killed something
docker exec C cat /sys/fs/cgroup/memory.max
docker exec C cat /sys/fs/cgroup/memory.current
docker exec C cat /sys/fs/cgroup/cpu.stat          # nr_periods, nr_throttled, throttled_usec
docker exec C cat /sys/fs/cgroup/cpu.max           # "200000 100000" = cpus 2.0
docker exec C cat /sys/fs/cgroup/pids.current
docker exec C cat /sys/fs/cgroup/pids.max
docker inspect -f '{{.State.OOMKilled}} {{.State.ExitCode}} {{.RestartCount}}' C
```

| `OOMKilled` | Exit | What it means |
| --- | --- | --- |
| true | 137 | PID 1 was OOM-killed |
| true | 0, still running | A **child** was killed; the container is up and partly broken |
| false | 137 | SIGKILL from elsewhere: `docker kill`, or a stop that timed out |
| false | 139 | SIGSEGV, or a runtime that hit its own ceiling (`128 + 11`) |
| false | 143 | SIGTERM with no handler, where the process was not PID 1 (`128 + 15`) |

## Health checks

```yaml
healthcheck:
  test: ["CMD", "wget", "-q", "-T", "2", "-O", "/dev/null", "http://127.0.0.1:3000/health"]
  interval: 5s
  timeout: 2s          # must be shorter than interval
  retries: 3
  start_period: 20s    # failures here do not count
  start_interval: 1s   # faster polling during start_period (Engine 25+)
```

Worst-case detection ≈ `retries × (interval + timeout)`.

```yaml
depends_on:
  db:
    condition: service_healthy     # gates startup order only
```

```bash
docker inspect -f '{{.State.Health.Status}}' C                       # starting|healthy|unhealthy
docker inspect -f '{{json .State.Health.Log}}' C                     # the last five attempts
docker compose up -d --wait                                          # fail if not healthy
docker compose up -d --wait --wait-timeout 60
```

`HEALTHCHECK NONE` in a Dockerfile disables one inherited from a base image.
**Docker Engine never restarts an `unhealthy` container.**

## Restart policies

```yaml
restart: unless-stopped     # no | on-failure[:N] | always | unless-stopped
```

```bash
docker run --restart on-failure:6 IMG
docker inspect -f '{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}' C
docker events --filter container=C --filter event=start
```

Back-off doubles from 100 ms and **resets after about 10 s of uptime**, so a process that crashes
slowly never backs off. Monitor `RestartCount`, not uptime.

## Shutdown

```yaml
stop_grace_period: 30s
stop_signal: SIGQUIT       # nginx wants this for a graceful stop
init: true                 # tini as PID 1: reaps zombies, forwards signals
```

```dockerfile
CMD ["node", "src/api.js"]          # exec form: node is PID 1 and sees SIGTERM
# CMD node src/api.js               # shell form: sh is PID 1 and ignores it
```

```bash
docker exec C ps -eo pid,comm       # what is PID 1?
time docker stop C
docker inspect -f '{{.State.ExitCode}}' C     # 0 = graceful, 137 = killed after the grace period
```

If you must use a shell: `sh -c 'exec node src/api.js'`.

## Secrets

```yaml
secrets:
  db_password:
    file: ./secrets/db_password.txt

services:
  db:
    secrets: [db_password]
    environment:
      POSTGRES_PASSWORD: !reset null                      # per service; !reset dies under <<:
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
```

```bash
docker compose config | grep -i password        # the only check that proves it
docker inspect -f '{{json .Config.Env}}' C
docker exec C tr '\0' '\n' < /proc/1/environ
docker exec C ls -l /run/secrets/
printf '%s' 'the-password' > secrets/db_password.txt      # printf, not echo: no trailing newline
```

Rotation on an existing Postgres volume needs both sides:

```bash
docker compose exec db psql -U app -c "ALTER ROLE app WITH PASSWORD 'new'"
printf '%s' 'new' > secrets/db_password.txt
docker compose up -d --force-recreate api worker
```

`uid`, `gid` and `mode` on a Compose secret are **Swarm-only** and silently ignored.

## Logging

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

```json
// /etc/docker/daemon.json - applies to new containers only
{ "log-driver": "local", "log-opts": { "max-size": "10m", "max-file": "3" } }
```

```bash
docker info --format '{{.LoggingDriver}}'
docker inspect -f '{{.HostConfig.LogConfig.Type}} {{json .HostConfig.LogConfig.Config}}' C
docker logs --since 10m --timestamps C
docker logs --tail 100 -f C
```

`json-file` does **not** rotate by default. `local` defaults to 20 MB × 5 and is compressed, but only
`docker logs` can read it.

## Scanning, SBOMs and attestations

```bash
docker save -o img.tar IMG
docker run --rm -v w6-trivy-cache:/root/.cache -v "$PWD:/scan" aquasec/trivy:0.77.0 \
  image --input /scan/img.tar --scanners vuln --severity HIGH,CRITICAL
#   --ignore-unfixed                 only findings with a fix
#   --format cyclonedx --output sbom.json
#   --ignorefile /scan/.trivyignore.yaml
#   --exit-code 1                    the CI gate
#   --skip-db-update                 reuse the cached database

trivy sbom sbom.json --severity HIGH,CRITICAL          # scan the SBOM, not the image
trivy config ./dir                                      # Dockerfiles, k8s, Terraform - NOT Compose
```

```yaml
# .trivyignore.yaml
vulnerabilities:
  - id: CVE-2026-59873
    paths: [usr/local/lib/node_modules/npm/node_modules/tar/package.json]
    statement: >-
      npm's bundled tar; the runtime container installs nothing, so no archive is ever extracted.
    expired_at: 2027-03-31
```

```bash
# Attestations need a docker-container builder; the default driver cannot write them.
docker buildx create --name b --driver docker-container
docker buildx build --builder b --sbom=true --provenance=mode=max -t REG/app:1.0 --push .
docker buildx imagetools inspect REG/app:1.0                                  # two manifests
docker buildx imagetools inspect REG/app:1.0 --format '{{json .SBOM}}'
docker buildx imagetools inspect REG/app:1.0 --format '{{json .Provenance}}'  # resolvedDependencies
```

If a build fails with `error getting credentials - err: exit status 1`, it is the credential helper,
not your registry. Point `DOCKER_CONFIG` at a directory whose `config.json` is `{}`.

## The socket

```bash
# This is root on the host. Run it once, understand it, then never mount the socket again.
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:29-cli \
  docker run --rm -v /:/host alpine:3.22 head -1 /host/etc/shadow

docker info --format '{{.SecurityOptions}}'      # rootless, userns, seccomp, apparmor
```

## Quick triage of a container that is misbehaving

```bash
docker inspect -f '{{.State.Status}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}} restarts={{.RestartCount}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' C
docker logs --tail 50 C
docker exec C cat /sys/fs/cgroup/memory.events /sys/fs/cgroup/cpu.stat
docker stats --no-stream C
docker exec C ps -eo pid,ppid,comm
docker events --since 10m --filter container=C
```
