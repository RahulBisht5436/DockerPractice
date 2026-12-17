# Week 07 Exercises

Five exercises. Exercise 2 is the **measurement** exercise and exercise 3 the **diagnosis** exercise;
exercises 1 and 4 are proved with tests that must fail. For all of them the written record (which
attacks are blocked, the numbers, the root cause) is the deliverable, not just a working stack.

## Starter material

- [app/](app/) - `week07-jobs`, the Week 05 job-queue application with four additions: secrets read
  from files, a slow endpoint, a fault you can trigger, and two load tools. Read its README first.
- [stack/](stack/) - the base Compose stack: proxy, API, worker, migrate, Postgres, Redis. It works,
  and it is not production-ready. **Every exercise layers an override file on top of it; none edits it.**
- [01-harden/](01-harden/) - `attack.sh` (eleven things an intruder would try) and `sudo-demo/`.
- [02-limits/](02-limits/) - `measure-usage.sh`, `oom-lab.sh` and `log-flood.sh`.
- [03-health/](03-health/) - `watch.sh` and `shutdown-under-load.sh`.
- [04-secrets/](04-secrets/) - `find-secret.sh`, which searches everywhere a password commonly leaks.
- [05-scan/](05-scan/) - `triage-template.md`.

```bash
cd stack
cp .env.example .env              # then change the password
docker compose up -d --wait       # builds week07-jobs:1.0 the first time
curl -s http://127.0.0.1:18700/ready
```

## Conventions for this week

**Override, never edit.** Each exercise produces one file: `compose.hardened.yaml`,
`compose.limits.yaml`, `compose.health.yaml`, `compose.secrets.yaml`. Run them stacked:

```bash
docker compose -f compose.yaml -f ../01-harden/compose.hardened.yaml up -d --wait
```

That is how production configuration is usually layered, and Week 08's capstone merges all four.
`docker compose -f ... config` shows the merged result; read it whenever a control seems not to apply.

**Prove controls with tests that must fail.** "I added `read_only: true`" is not evidence. "Writing to
`/home/node` now fails with `Read-only file system`" is.

**Scripts are bash.** On Windows run them from Git Bash or WSL. They need the stack's project name
(`week07`) and the published port 18700, so run one stack at a time.

**Resources.** Exercise 2 deliberately runs containers out of memory. Docker Desktop needs about 3 GB
for this week; the OOM experiments are capped at 128 MB each, so they cannot take the VM down.

---

## Exercise 1 - Harden it

**Goal**: apply non-root users, a read-only root filesystem, dropped capabilities and
`no-new-privileges` to every service, and prove each control with an attack that now fails.

**Part A - the baseline**

1. Start the base stack and run `01-harden/attack.sh`. Record which of the eleven actions are allowed.
2. The API already runs as UID 1000. Which attacks did that alone stop, and which did it not?
3. Read the `CapEff` line `attack.sh` prints. A non-root process has no effective capabilities, so why
   do capabilities matter at all for a container that runs as non-root?

**Part B - harden**

Write `01-harden/compose.hardened.yaml` so that, for **every** service (proxy, api, worker, migrate,
db, redis):

1. The root filesystem is read-only. Find out which paths each service genuinely needs to write, and
   give it exactly those as `tmpfs` (or keep its existing volume). Start with the API: what does it
   need? Then Postgres, Redis and nginx, which all need something.
2. All capabilities are dropped. Postgres, Redis and nginx start as root and switch user, which needs
   capabilities. Make each one start as its unprivileged user instead. What UID is each?
3. `no-new-privileges` is set.
4. `/tmp`, where it exists, cannot hold an executable.
5. The application containers cannot reach the internet. The proxy must still reach the API.

Run `attack.sh compose.hardened.yaml`. Then post a job through the proxy, and check it was processed.

**Part C - what no-new-privileges and the socket are about**

1. Build `01-harden/sudo-demo` and run `docker run --rm week07-sudo-demo`. The image "runs as
   non-root". Then run it with `--cap-drop ALL`, and with `--security-opt no-new-privileges:true`.
   Explain each result.
2. Run a container as UID 0 with `--cap-drop ALL` and try to append to `/etc/passwd`. Then add
   `--read-only`. What does this tell you about relying on dropped capabilities alone?
3. Run this, which gives a container nothing but the Docker socket, and explain what it shows:

   ```bash
   docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:29-cli \
     docker run --rm -v /:/host alpine:3.22 head -1 /host/etc/shadow
   ```

**Acceptance criteria**

- `attack.sh compose.hardened.yaml` reports `blocked` for every probe except number 5, and you can say
  which exercise fixes number 5.
- Every service is healthy, and a job posted through the proxy reaches `done`.
- For each control, a one-sentence statement of the attack it prevents.
- A one-paragraph answer to "a vendor's monitoring agent needs `/var/run/docker.sock`; what are you
  agreeing to?"

**Self-check**

```bash
docker compose -f compose.yaml -f ../01-harden/compose.hardened.yaml ps
docker inspect -f '{{.Config.User}} ro={{.HostConfig.ReadonlyRootfs}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}}' week07-db-1
docker exec week07-api-1 grep -E 'CapEff|NoNewPrivs' /proc/1/status
```

---

## Exercise 2 - Limits (measurement and diagnosis)

**Goal**: size memory, CPU and PID limits from measured usage, trigger out-of-memory failures on
purpose, and learn to tell them apart from the evidence.

**Part A - measure**

1. With your hardened stack running, run `02-limits/measure-usage.sh 10 ../01-harden/compose.hardened.yaml`.
   It drives four load levels at the API and samples `docker stats`. Record peak memory and CPU for the
   API and the worker, and `docker stats --no-stream` for db, redis and proxy.
2. How many processes does the proxy have? Why that number?

**Part B - run out of memory**

1. Run `02-limits/oom-lab.sh`. It runs the same memory-hungry program four ways. Fill in:

   | Case | Exit code | `OOMKilled` | What killed it | Survived (s) |
   | --- | --- | --- | --- | --- |
   | Buffers, `--memory 128m` | | | | |
   | Buffers, `--memory 128m --memory-swap 128m` | | | | |
   | JS heap, `--memory 128m --memory-swap 128m` | | | | |
   | JS heap, `--max-old-space-size=64` | | | | |

2. Why did case 1 survive longer than case 2, and get further, with the same `--memory`?
3. Look at the first line of each case: the V8 heap limit. Measure it for limits from 64 MB to 2 GB:
   `docker run --rm --memory 256m week07-jobs:1.0 node -e "console.log(require('v8').getHeapStatistics().heap_size_limit/1048576)"`.
   What does that mean for a Node container with a 256 MB limit?
4. Start `node src/memhog.js buffer 16` with `docker compose exec` inside the running API container,
   then lower the container's limit with `docker update --memory 128m --memory-swap 128m`. Afterwards,
   is the container running? What do `OOMKilled` and the restart count say? What does
   `/sys/fs/cgroup/memory.events` inside the container say? Write the diagnostic rule this teaches.

**Part C - processes**

1. `docker run --rm --pids-limit 32 week07-jobs:1.0 node src/spawn-many.js 100`. How many children
   started, and with what error did the rest fail? How many tasks did Node itself use before spawning?

**Part D - logs**

1. Run `02-limits/log-flood.sh`. How much did each logging configuration keep of a 20 MB burst?
2. What is the daemon's default driver on your machine, and does it rotate?

**Part E - set the limits**

1. Write `02-limits/compose.limits.yaml`: memory (without swap), CPU and PID limits for every
   service, sized from Part A, plus log rotation. Write the reasoning for each number as a comment.
2. For each Node service, set the V8 heap ceiling inside the container limit. For Redis, set its own
   memory ceiling and choose an eviction policy. Which policy is correct for a job queue, and why?
3. Apply it on top of the hardened stack, verify every limit with `docker inspect`, and run
   `measure-usage.sh` again on a **fresh volume**. Did any limit cost throughput?

**Acceptance criteria**

- A filled-in table for Part B, with a sentence explaining each row.
- A diagnostic rule: what exit code 137, `OOMKilled: true`, and the restart count each tell you, and
  what they do not.
- `compose.limits.yaml`, with every number justified by a measurement or a configuration value.
- Before-and-after throughput numbers for the same workload on the same data.

---

## Exercise 3 - Health, restarts and shutdown (diagnosis)

**Goal**: detect a service that is running but not serving, learn what Docker does (and does not do)
about it, measure restart back-off, and stop a service under load without failing requests.

**Part A - running is not serving**

1. Start the base stack (plus your hardened and limits files if you like). Send the API the fault
   signal: `docker compose kill -s SIGUSR2 api`. Request `GET /` through the proxy with a 5 s timeout.
2. What do `docker compose ps` and `docker inspect -f '{{.State.Status}}'` say about the API?

**Part B - detect it**

1. Write `03-health/compose.health.yaml`, giving the API a healthcheck. Use the image's own
   `src/healthcheck.js`, or `wget` (which Alpine has). Decide `interval`, `timeout`, `retries` and
   `start_period`, and calculate the worst-case time from wedge to `unhealthy`.
2. Make the proxy wait for the API to be **healthy** before it starts.
3. Restart the stack, wedge the API again, and time detection with `03-health/watch.sh week07-api-1`.
   Did it match your calculation?
4. Now look at the restart count. Did Docker restart the unhealthy container? What does
   `restart: unless-stopped` act on?
5. Liveness versus readiness: stop `db` and watch the API's health and `GET /ready`. Should the API's
   healthcheck call `/ready`? What would happen to the API if it did, during a 30-second database
   outage, in an orchestrator that restarts unhealthy containers?

**Part C - restart policies and crash loops**

1. Run a container that exits immediately with `--restart on-failure:6`:
   `docker run -d --name w7-crash --restart on-failure:6 alpine:3.22 sh -c 'date +%T.%N; exit 3'`.
   After 60 seconds, read `docker logs w7-crash`. Calculate the delay between each restart. What is
   the pattern, and what is it for?
2. What does the restart count look like for a service that crashes every 15 seconds instead?

**Part D - graceful shutdown under load**

1. Run `03-health/shutdown-under-load.sh`. It sends 20 three-second requests, stops the API while they
   are in flight, and reports what the clients saw. Record the stop time and the statuses.
2. Now make the shutdown wrong, the way many real images are: an override with
   `command: ["sh", "-c", "node src/api.js; echo api exited"]`. Run the script with it. What changed,
   and why?
3. A third run: keep the wrapper and add `init: true`. Did that fix it? Explain why or why not.
4. Set a `stop_grace_period` that suits this API. What must it be longer than?

**Acceptance criteria**

- A root-cause sentence for Part A: why the platform considered the API fine.
- A measured detection time that matches your calculation within one interval.
- A clear statement of what Docker Engine and Compose do with an `unhealthy` container, and two ways to
  get a restart when one is needed (with the cost of each).
- The restart delays from Part C.
- Three shutdown measurements from Part D, with an explanation for each.

---

## Exercise 4 - Secrets

**Goal**: move the database password out of environment variables and into files, and prove it no
longer appears anywhere it used to.

1. With the base stack running, run `04-secrets/find-secret.sh`. Record every place the password is
   found.
2. Create `stack/secrets/db_password.txt` (the repository's `.gitignore` already excludes `secrets/`).
   Create it with `echo`, so that it ends with a newline.
3. Write `04-secrets/compose.secrets.yaml`:
   - a top-level `secrets:` entry backed by that file;
   - Postgres reads it through `POSTGRES_PASSWORD_FILE`;
   - the API, worker and migrate read it through `PGPASSWORD_FILE` (the app supports `NAME_FILE` for
     its password: read `app/src/config.js`);
   - `PGPASSWORD` and `POSTGRES_PASSWORD` no longer appear in any service's environment.
     (Hint: `!reset`.)
4. Recreate the stack on a **fresh volume**, and run `find-secret.sh compose.secrets.yaml` again.
5. Inside the API container, look at `/run/secrets/`: who owns the file, with what mode? Can the
   `node` user read it? Run `node src/print-config.js` and read `pgPasswordSource`.
6. The file ends with a newline, and authentication still works. Find the line in `config.js` that
   makes that true, and find out what the Postgres image does with the same newline. What would happen
   with a client that read the file verbatim?
7. Change the password in the file and restart the stack **without** removing the volume. Can the API
   connect? Why not, and what does a real password rotation require?
8. Where is the password still visible after this exercise? Who can read it there?

**Acceptance criteria**

- `find-secret.sh compose.secrets.yaml` reports `not found` in `docker compose config`, every
  `docker inspect`, every `/proc/1/environ` and the logs.
- The stack works on a fresh volume with the password delivered only as a file.
- A paragraph listing where environment variables leak, from your own `find-secret.sh` output.
- An honest list of what file-based Compose secrets do **not** protect against.

---

## Exercise 5 - Scan, SBOM and triage

**Goal**: scan this week's and Week 06's images, produce SBOMs, and write a triage note that classifies
every critical and high finding as fix, accept with reason, or not reachable.

Use the Trivy conventions from Week 06: scan a saved tarball so that the scanner never gets the Docker
socket, and keep the database in the `w6-trivy-cache` volume.

1. Scan `week07-jobs:1.0`, `week06-node:before`, `week06-node:alpine` and `week06-hello:scratch` for
   HIGH and CRITICAL findings. Record counts, and counts with `--ignore-unfixed`.
2. Generate a CycloneDX SBOM for `week07-jobs:1.0` with Trivy (`--format cyclonedx`). How many
   components does it list? Find `pg`, `pino` and `redis` in it. Is Node.js itself in it?
3. Scan the **SBOM** instead of the image (`trivy sbom`). Are the results the same? Why is scanning
   an SBOM useful a month after an image was built?
4. Build `week07-jobs:1.0` with BuildKit's own SBOM attestation
   (`docker buildx build --sbom=true --output type=oci,dest=jobs.oci.tar ...`, or push to a local
   registry and use `docker buildx imagetools inspect --format '{{json .SBOM}}'`). Compare the
   component count with Trivy's.
5. Pick the image with the most findings. Copy `05-scan/triage-template.md` and fill it in for every
   CRITICAL and HIGH finding: where it lives (`PkgPath`), whether the running application can reach
   it, and a decision with a reason.
6. Turn your accept and not-reachable decisions into a `.trivyignore.yaml` with a `statement` and an
   `expired_at` date for each, and measure what it buys you: run the scan with `--exit-code 1` with
   and without the file. Give one entry a date in the past and check whether it still applies. If
   the gate is still red, say what would actually turn it green.
7. Run Trivy's misconfiguration scanner on this week's Dockerfile and Compose files
   (`trivy config`). Does it find anything exercise 1 did not already fix?

**Acceptance criteria**

- A table of findings per image, all and fixable.
- An SBOM file and its component count, and an answer to "is the Node.js runtime in it?".
- A completed triage note where every row has a decision a reviewer could check.
- A `.trivyignore.yaml` where every entry has a reason and an expiry date, evidence of which entries
  applied and which did not, and a named change that gets the gate to exit 0.

---

## Cleanup

```bash
cd stack
docker compose -f compose.yaml down -v
docker rm -f w7-crash 2>/dev/null
docker image rm week07-sudo-demo 2>/dev/null
docker ps -a --filter label=course=docker-practice
docker volume ls --filter label=course=docker-practice
```
