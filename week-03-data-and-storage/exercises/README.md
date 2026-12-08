# Week 03 Exercises

Five exercises. Exercise 3 is a **measurement** exercise and exercise 4 is a **diagnosis** exercise: for
both, the written record (numbers and root-cause sentences) is the deliverable, not just a working
container.

Starter material:

- [app/](app/) - a notes API that stores notes as JSON lines in `DATA_DIR` (default `/data`), runs as the
  non-root `node` user, and reports through `/health` and `/info` whether its data directory is writable.
- [bench/io-bench.sh](bench/io-bench.sh) - a small-file I/O benchmark used in exercise 3.

Build the app once before starting:

```bash
cd app
docker build -t week03-notes:1.0 .
```

## Conventions for this week

**Label every volume you create**, so you can clean up without touching anything else on your machine:

```bash
docker volume create --label course=docker-practice notes-data
```

**Sending a note.** Pick the line for your shell. Windows PowerShell 5.1 strips the inner quotes when it
passes JSON to `curl.exe`, so use `Invoke-RestMethod` there.

```bash
curl -s -X POST localhost:3000/notes -H 'content-type: application/json' -d '{"text":"hello"}'
```

```powershell
Invoke-RestMethod -Method Post -Uri http://localhost:3000/notes -ContentType application/json -Body '{"text":"hello"}'
```

Reading is the same everywhere: `curl -s localhost:3000/notes` (use `curl.exe` on Windows PowerShell).

---

## Exercise 1 - The writable layer is disposable

**Goal**: Prove what survives which lifecycle action, then make data survive with a named volume.

**Tasks**

1. Run the app **without** any mount, add two notes, and run `docker diff` on the container. Which file
   appeared, and in which layer does it live?
2. `docker stop` then `docker start` the same container. How many notes are there?
3. `docker rm -f` it and `docker run` a new one with the same name. How many notes now?
4. Create a labelled named volume `notes-data`, run the app with `-v notes-data:/data`, add three notes,
   remove the container, start a new one with the same volume, and count the notes.
5. Inspect the volume with `docker volume inspect`. Then list its contents **without** the app, using a
   throwaway `alpine:3.22` container. You should find a file you never wrote. Where did it come from?
6. Delete that file from the volume, then start the app image again on the same volume. Does the file
   come back? Explain why.
7. Now run the app with a **bind mount** of an empty host directory at `/data` instead. Is that file
   present? What does `/info` report for `seedFilePresent`?
8. Fill in, from your own observations:

   | Action | Notes survive? |
   | --- | --- |
   | `stop` / `start`, no volume | |
   | `rm` + `run`, no volume | |
   | `rm` + `run`, named volume | |
   | Image seed file appears: empty named volume | |
   | Image seed file appears: non-empty named volume | |
   | Image seed file appears: bind mount | |

**Acceptance criteria**

- Your table matches what actually happened, and every row has a one-sentence explanation.
- You can name the mechanism behind rows 4 to 6 (copy-up) and state its two conditions.

**Self-check**

```bash
docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} -> {{.Destination}}{{println}}{{end}}' notes
docker run --rm -v notes-data:/v:ro alpine:3.22 ls -ln /v
```

---

## Exercise 2 - Postgres: three ways to lose a database

**Goal**: Reproduce the three most common real-world Postgres-in-Docker data incidents, so you recognise
them on sight.

**Part A - the anonymous-volume trap**

1. Run `postgres:16-alpine` with `POSTGRES_PASSWORD` set and **no** `-v`. Wait for it with
   `docker exec pg pg_isready -U postgres`.
2. Create a table and insert three rows:
   `docker exec pg psql -U postgres -c "CREATE TABLE orders(id int); INSERT INTO orders VALUES (1),(2),(3);"`
3. Before removing anything, run `docker inspect -f '{{json .Mounts}}' pg`. Where is the data?
4. `docker rm -f pg`, start a new identical container, and query the table.
5. Find the original data on disk with `docker volume ls -f dangling=true`. Explain why it is there and why
   the new container did not use it.

**Part B - the "password is ignored" trap**

1. Start Postgres with a **named** volume `pgdata` at `/var/lib/postgresql/data` and
   `POSTGRES_PASSWORD=first-pass`. Create the same table.
2. Remove the container and start a new one on the same volume, with `POSTGRES_PASSWORD=second-pass`,
   attached to a user-defined network: `docker network create w3net` and `--network w3net`. Week 04
   explains why the network is needed.
3. From a **separate** client container on the same network, try both passwords:
   ```bash
   docker run --rm --network w3net -e PGPASSWORD=second-pass postgres:16-alpine psql -h pg -U postgres -c "select 1"
   docker run --rm --network w3net -e PGPASSWORD=first-pass  postgres:16-alpine psql -h pg -U postgres -c "select 1"
   ```
4. Find the log line that explains the result (`docker logs pg`).

**Part C - the wrong-path trap**

1. Start Postgres with `-v pgwrong:/var/lib/postgres` (note the missing `ql`).
2. List every mount with `docker inspect`. How many are there, and which one holds the database?
3. Check the size of `pgwrong` with a throwaway container. What would happen on the next redeploy?

**Part D - read before you bump**

Compare `docker image inspect -f '{{json .Config.Volumes}}'` for `postgres:16-alpine` and
`postgres:18-alpine`, and the value of `PGDATA` in each. Then start `postgres:18-alpine` with a volume at
`/var/lib/postgresql/data` and read the logs. Write down what would happen if a team bumped the tag from
16 to 18 in a deploy file without reading the release notes.

**Acceptance criteria**

- For each part, a one-sentence root cause and a one-line prevention.
- In Part B you can explain why the **old** password works.
- In Part C you can point at the anonymous volume that actually received the data.

---

## Exercise 3 - Bind mounts for development (measurement)

**Goal**: Build a live-reload development loop, hit its two classic bugs, and measure the cost of bind
mounts on your own machine.

**Part A - `node_modules` shadowing**

1. Copy `app/` to a scratch directory (so the starter stays clean) and **do not** run `npm install` on the
   host.
2. Bind-mount that directory over `/app` and run the image: `docker run --rm -v "<dir>:/app" week03-notes:1.0`.
3. Record the error. Explain exactly which directory hid which.
4. Fix it **without** installing anything on the host, by adding a second mount for `/app/node_modules`.
   Explain why the fix works, and where the modules now come from.

**Part B - live reload**

1. Run the fixed container with `node --watch server.js` as the command and `DATA_DIR=/tmp`, publishing a
   port.
2. Edit the `/health` response text in your scratch copy **from your editor on the host**. Does the
   server restart? Wait at least 10 seconds before deciding.
3. Make an equivalent edit **from inside the container** with `docker exec ... sed -i ...`. Does it restart
   now?
4. Write down what this tells you about file-change events on your platform.

**Part C - measure it**

Run the benchmark on three targets, **three times each**, and record the median:

```bash
# from week-03-data-and-storage/exercises
docker volume create --label course=docker-practice w3bench
docker run --rm -v "$(pwd)/bench:/bench:ro" alpine:3.22 sh -c "mkdir -p /layer && sh /bench/io-bench.sh /layer"
docker run --rm -v "$(pwd)/bench:/bench:ro" -v w3bench:/volume alpine:3.22 sh /bench/io-bench.sh /volume
docker run --rm -v "$(pwd)/bench:/bench:ro" -v "<empty-host-dir>:/bind" alpine:3.22 sh /bench/io-bench.sh /bind
```

(PowerShell: replace `$(pwd)` with `${PWD}`.)

| Target | Write 3,000 files | Read 3,000 files | Delete |
| --- | --- | --- | --- |
| Container writable layer | | | |
| Named volume | | | |
| Bind mount | | | |

Then time `npm ci` for the app with `node_modules` on a named volume versus on a bind mount.

**Acceptance criteria**

- Part A: you reproduced `Cannot find module` and fixed it without a host install.
- Part B: you know whether host edits trigger reloads on your machine, and you can name the fix for your
  platform.
- Part C: a filled-in table with medians, and one sentence on where `node_modules` should live on your
  machine. If you are on Linux and the numbers are all similar, that is the correct result; say why.

---

## Exercise 4 - Permissions (diagnosis)

**Goal**: Reproduce `EACCES` and `EROFS` for a non-root container, fix them properly, and rank the fixes.

**Tasks**

1. Run the app with `-e DATA_DIR=/srv/notes -v w3perm:/srv/notes` (a path the image did not prepare).
   Read the first log line, then call `/health` and `/info`.
2. Using only `docker exec`, find the two facts that explain the error: the process's UID, and the
   mountpoint's owner and mode.
3. Fix it in **three** different ways, verifying each with `/info`:
   - (a) mount at the path the image *did* prepare;
   - (b) a one-off `chown` with a throwaway root container;
   - (c) `--user root`.
4. Rank the three fixes, plus `chmod 777`, from best to worst, with a reason for each.
5. Run the app with the volume mounted `:ro`, and separately with `--read-only` and no volume. Record the
   error code each time.
6. Make the `--read-only` container work with a **tmpfs** at `/data`, limited to 16 MB and private to UID
   1000. Inspect the mountpoint's mode. Then run `docker run --rm --tmpfs /scratch alpine:3.22 ls -ldn /scratch`
   and explain why setting `mode` mattered.
7. Look at the app's `Dockerfile`. Which two lines prevent the error from task 1 when the default path is
   used?

**Acceptance criteria**

- A root-cause sentence for task 1 that names the UID, the owner and the reason the owner is what it is.
- Three working fixes and a justified ranking.
- `EROFS` correctly attributed in task 5, and a working read-only container in task 6.

---

## Exercise 5 - Backup and restore

**Goal**: Back up and restore a volume, take a consistent database backup, and prove both by restoring.

**Part A - volume backup**

1. Back up `notes-data` from exercise 1 to a host directory as a `.tgz`, mounting the volume **read-only**.
2. List the archive with numeric owners (`tar tzvf`). Who owns the files?
3. Restore it into a **new** labelled volume `notes-restored`.
4. Run the app on `notes-restored`, confirm the note count matches, then **add a note**. The write is the
   real test: why?

**Part B - logical database backup**

1. Start Postgres on `pgdata` from exercise 2 (which has the `orders` table).
2. Take a custom-format dump with `pg_dump -Fc`, writing it **inside** the container, then copy it out with
   `docker cp`.
3. Start a second Postgres container on a new volume, copy the dump in, and `pg_restore` it. Verify the
   row count.
4. **Windows PowerShell users**: also try `docker exec pg pg_dump -U postgres -Fc postgres > app-redirect.dump`,
   compare the two file sizes, and try restoring the redirected one. Explain the result.

**Part C - the root-owned file trap**

1. Create a new labelled volume. Run the app on it **once** with `--user root` and add a note.
2. Run it again normally (as `node`). Call `/health`, then try to add a note.
3. Explain why `/health` says `ok` while writes fail, and what that says about the health check's design.
   Fix the volume.

**Part D - write the runbook**

Write a five-line restore runbook for `notes-data`: where backups are, how to restore, how to verify,
how to switch the app over, and what the RPO is if backups run nightly.

**Acceptance criteria**

- A restored volume that the non-root app can both read **and write**.
- A restored database with the correct row count.
- An explanation of why you used `pg_dump` rather than tarring `pgdata` while Postgres was running.
- A runbook someone else could follow.

---

## Cleanup

Delete only what this week created:

```bash
docker rm -f notes pg pg2 2>/dev/null
docker network rm w3net
docker volume ls -f label=course=docker-practice             # review first
docker volume rm $(docker volume ls -q -f label=course=docker-practice)
docker volume rm pgdata pgrestore pgwrong w3perm 2>/dev/null # any you created without a label
```

```powershell
docker volume ls -q -f label=course=docker-practice | ForEach-Object { docker volume rm $_ }
```

Do **not** run `docker volume prune` as a shortcut. On a machine with other projects, it deletes data
you did not list (concepts section 12).
