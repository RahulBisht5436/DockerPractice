# Week 05 Exercises

Five exercises. Exercise 2 is a **diagnosis** exercise and exercise 4 is a **measurement** exercise. For
both, the written record (root cause, numbers) is the deliverable, not just a working stack.

Starter material:

- [app/](app/) - `week05-jobs`, a job-queue API and worker on Postgres and Redis. Read its README first.
- [01-translate/](01-translate/) - `manual-stack.sh`, the whole stack as hand-written `docker` commands.
- [02-startup/](02-startup/) - a Compose stack with a startup-ordering bug.
- [03-config/](03-config/) - a base file, a dev override, a CI file, `defaults.env` and `.env.example`.
- [04-dev-loop/](04-dev-loop/) - a base file and `measure-reload.sh`.
- [05-operations/](05-operations/) - the full reference stack: nginx proxy, API, worker, migrate,
  Postgres, Redis.

Build the image once before starting:

```bash
cd app
docker build -t week05-jobs:1.0 .
```

## Conventions for this week

**Secrets in `.env`, never in the repository.** Every folder has a `.env.example`; copy it to `.env`
(which the repository's `.gitignore` excludes) and change the password. The values are local practice
values only. Week 07 replaces environment-variable secrets with Compose secrets.

**Label what you create** with `course: docker-practice` under each service, network and volume, as the
starter files do, so you can find it again.

**Read the merged file.** `docker compose config` prints the fully merged, interpolated model that
Compose will actually run. When something surprises you, start there.

**Windows**: the `.sh` scripts run in Git Bash or WSL. `docker compose` itself works the same from
PowerShell. To send JSON from PowerShell, use `Invoke-RestMethod`:

```powershell
Invoke-RestMethod -Method Post -Uri http://127.0.0.1:18500/jobs -ContentType application/json -Body '{"text":"hello"}'
```

---

## Exercise 1 - Translate: from `docker run` to `compose.yaml`

**Goal**: Express a stack you could already run by hand as one declarative file, and prove the two are
equivalent rather than assuming it.

**Tasks**

1. Read `01-translate/manual-stack.sh` and run it:
   `PGPASSWORD=change-me-local-only ./manual-stack.sh up`. Check `http://127.0.0.1:18510/ready`.
2. Write `compose.yaml` that produces the same stack: same images, commands, environment, networks
   (including the internal one), volume, healthchecks, restart policies, published port and labels.
   Use the project name `week05-translate`.
3. Replace the script's `wait_healthy` loop and its one-off migrate run with Compose features, not shell.
4. Avoid repeating the five application environment variables three times.
5. Validate with `docker compose config --quiet`, then run it with `docker compose up -d --wait`.
6. Prove equivalence: for each container, compare image, command, restart policy, published ports,
   healthcheck, mount destinations, networks and the application environment variables between the two
   stacks, using `docker inspect`. Explain every difference that remains.
7. List what Compose added that the script never had: container names, labels, network aliases.

**Acceptance criteria**

- `docker compose up -d --wait` returns only once everything is healthy, and `/ready` returns 200.
- A difference list where every remaining difference has a one-sentence explanation.
- No `sleep` and no shell loops in your Compose file.

**Self-check**

```bash
docker compose ps
docker compose config | less
docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}: {{$v.Aliases}}{{println}}{{end}}' week05-translate-api-1
```

---

## Exercise 2 - Startup ordering (diagnosis)

**Goal**: Reproduce a stack that fails on first start and works on the second, find the root cause, and
fix it in both of the places it has to be fixed.

**Part A - reproduce**

1. In `02-startup/`, copy `.env.example` to `.env`, then `docker compose up -d` on a **fresh** volume
   (`docker compose down -v` first if you have run it before). Wait 10 seconds.
2. `docker compose ps -a`. Which services exited, with which exit code?
3. Read the API's logs. What is the error code, and what was the API trying to do?
4. Run `docker compose up -d` again **without** removing the volume. What happens now? Why does it work
   the second time?
5. Count how many times Postgres logs `ready to accept connections` on the first start. Why more than
   once? What does that mean for anything that waits on that log line?

**Part B - fix the ordering in Compose**

1. Add healthchecks to `db` and `redis`, and change `depends_on` to wait for `service_healthy`.
2. Make the API and worker wait for `migrate` to **finish successfully**, not just to start.
3. Make the `db` healthcheck use TCP (`pg_isready -h 127.0.0.1`), and explain why the default Unix-socket
   check is the wrong test during first-time initialisation. Prove it: start a fresh Postgres container
   and poll `pg_isready` with and without `-h 127.0.0.1` every 50 ms during startup.
4. Verify on a fresh volume with `docker compose up -d --wait`.

**Part C - why Compose ordering is not enough**

1. With the fixed stack running, stop `db` for 5 seconds and start it again while requesting `/jobs`
   every 0.2 s. Record the status codes. Did the API restart?
2. Simulate a Docker daemon restart or host reboot, where restart policies start containers in no
   particular order: `docker stop` the API and database containers, `docker start` the API, wait 20
   seconds, then `docker start` the database. Do this with `DB_CONNECT_ATTEMPTS=1` and with `15`. Record
   the API's restart count and final state each time.

**Acceptance criteria**

- A root-cause sentence for Part A that explains both the failure and why the second run succeeds.
- A fixed `compose.yaml` that works on a fresh volume, every time.
- An answer to "why do I need application retries if I have healthchecks?" that uses your Part C
  numbers.

---

## Exercise 3 - Configuration and environments

**Goal**: Know exactly which value wins, and where it came from, for every setting.

Work in `03-config/` and copy `.env.example` to `.env`. Use
`docker compose run --rm --no-deps api node src/print-config.js` to see what the container gets.

**Tasks**

1. Run the probe with no extra flags. For `APP_ENV`, `LOG_LEVEL`, `GREETING` and `NODE_ENV`, write down
   the value and **which file or layer it came from**. Note that `defaults.env` sets all of the first three.
2. Set `GREETING` in your shell and run the probe again. Then use `docker compose run -e GREETING=...`.
3. Run with `-f compose.yaml -f compose.ci.yaml`. What changed, what disappeared, and what happened to
   `compose.override.yaml`? Check the ports in `docker compose config` for both setups.
4. Add a variable to `.env` that `compose.yaml` does not reference. Does it reach the container?
5. Remove `.env` and run `docker compose config`. Read the error.
6. List the services with and without `--profile tools`. Start the `shell` service and use it to `dig api`.
7. Bring the stack up and look for the database password with `docker compose config` and
   `docker inspect`. Write down who can see it.
8. Draw the precedence order, from highest to lowest, separately for **interpolation** (`${...}` in the
   file) and for **container environment variables**.

**Acceptance criteria**

- A table of every value from task 1 with its source.
- Two correct precedence lists, interpolation and container environment, and the one-sentence difference
  between `.env` and `env_file:`.
- An answer to task 7 that says why environment variables are a weak place for secrets.

---

## Exercise 4 - The development loop (measurement)

**Goal**: Measure three development loops on your machine and pick the right one with data.

`04-dev-loop/measure-reload.sh` edits `workdir/src/message.js` (a scratch copy of `../app`), then times
how long until `GET /` serves the new message.

**Tasks**

1. Measure the **rebuild** loop: `./measure-reload.sh rebuild 5`.
2. Write `compose.bind.yaml`, an override that bind-mounts `./workdir/src` over `/app/src` and runs
   `node --watch src/api.js`. Measure it: `./measure-reload.sh bind 5 compose.bind.yaml`.
3. Write `compose.watch.yaml`, an override with a `develop.watch` section that **syncs** `./workdir/src`
   into `/app/src` (with `node --watch` as the command), and **rebuilds** when `package-lock.json` changes.
   Measure it: `./measure-reload.sh watch 5 compose.watch.yaml`.
4. Fill in the table with the median of five runs:

   | Loop | Median save-to-served (ms) | Notes |
   | --- | --- | --- |
   | Rebuild | | |
   | Bind mount + `node --watch` | | |
   | `develop.watch` sync + `node --watch` | | |

5. Look at the owner of `/app/src/message.js` inside the container after a sync. Does a sync into a
   non-root container work?
6. Explain why you would still need the `rebuild` rule, and what `sync+restart` is for.

**Acceptance criteria**

- A filled-in table from your own machine, with a sentence explaining each number.
- Your two override files, working.
- A recommendation for your team's machines, with the platform caveat stated.

---

## Exercise 5 - Operations

**Goal**: Operate a running multi-service stack: scale it, debug it, run one-off tasks, stop it safely,
and tear it down without losing data by accident.

Work in `05-operations/` and copy `.env.example` to `.env`. Then `docker compose up -d --wait`.

**Tasks**

1. **Scale workers.** Post 30 jobs with one worker and time how long until none are left un-done. Repeat
   with `--scale worker=3`. Which worker processed which jobs? (Query `processed_by` in Postgres with
   `docker compose exec db psql ...`.)
2. **Scale the API behind the proxy.** `--scale api=3`, then send 30 requests to `GET /` and tally
   `servedBy`. Restart the proxy and tally again. Explain both results.
3. Fix the proxy configuration so it follows scaling without a restart, and spreads requests evenly.
   Prove it with 90 requests, and prove scaling back down to 1 produces no errors.
4. Try `--scale proxy=2`. Read the error and explain it.
5. **Debug.** Use `docker compose logs` with `--tail`, `--since` and a service name; `docker compose exec`
   to run a command in the API container (which UID does it run as?); and `exec db psql` to query the
   jobs table.
6. **One-off tasks.** Run the migration as a one-off with `docker compose run --rm migrate`. Is it safe to
   run twice? Are any containers left behind?
7. **Stop safely.** Time `docker compose stop worker` and `docker compose stop api`. What would the time be
   if the processes ignored `SIGTERM`?
8. **Tear down.** Compare `docker compose down` and `docker compose down -v`: which volumes exist after
   each, and do the jobs survive `down` followed by `up`?

**Acceptance criteria**

- Timings for task 1, and a tally for each step of tasks 2 and 3, with explanations.
- A working proxy fix, with a sentence on what each new directive does.
- A one-paragraph rule for your team about `down -v`.

---

## Cleanup

From each exercise folder you used:

```bash
docker compose down -v
```

Exercise 1's manual stack: `./manual-stack.sh purge`. Check for anything left:

```bash
docker ps -a --filter label=course=docker-practice
docker volume ls --filter label=course=docker-practice
```

`docker compose down -v` deletes only the volumes **this project** declares. It is safe here because the
data is disposable; in any shared script it is the most dangerous command in this week.
