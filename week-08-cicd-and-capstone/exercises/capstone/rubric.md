# Capstone rubric

The capstone is the job-queue stack taken through every week's standard at once. One row per week,
and every row is **checkable by a command** - that is the constraint that makes this a rubric rather
than a wish list. If a row cannot be checked automatically, it is written too vaguely.

You are building two things:

1. `compose.prod.yaml` plus whatever override files it needs: the stack that satisfies every row.
2. `verify.sh`: a script that checks every row against the running stack and the built image, prints
   one line per row, and exits non-zero if any row fails.

`verify.sh` is the deliverable people underestimate. Hardening that nobody re-checks decays within
two sprints, usually during an incident when somebody adds `read_only: false` to get a debugger
working and never takes it out. A rubric you can run is the only version that survives.

## The rows

| # | Week | Requirement | Checked by |
| --- | --- | --- | --- |
| 1 | 01 | Every container and volume carries the `course=docker-practice` label, and nothing is left orphaned after `down` | `docker ps -a --filter label=…`, `docker volume ls --filter label=…` |
| 2 | 02 | The image is built from a Dockerfile with an exec-form `CMD`, a `.dockerignore`, and no secret in any layer | `docker history`, `docker image inspect .Config.Cmd` |
| 3 | 03 | Postgres data survives `docker compose down` and a restart; a documented backup command restores into an empty volume | Post a job, `down`, `up`, read the job back |
| 4 | 04 | The database and Redis are on an `internal` network and are not reachable from the host; only the proxy publishes a port, bound to `127.0.0.1` | `docker compose port`, a connection attempt from the host |
| 5 | 05 | The whole stack starts from one `docker compose up -d --wait` with correct `depends_on` conditions, and `migrate` runs to completion before the API starts | `docker compose up --wait`, service states |
| 6 | 06 | The image is multi-stage, its base is pinned by digest, it carries no package manager, and it is under 100 MB | `docker image inspect`, `command -v npm` inside, Dockerfile grep |
| 7 | 07 | Every service: non-root, `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges`, memory and PID limits, log rotation, a healthcheck on the API, and the database password delivered as a file | `docker inspect` per service |
| 8 | 08 | The deployed image is referenced **by digest**, has SBOM and provenance attestations, is signed, and the signature verifies before anything starts | `docker compose config`, `imagetools inspect`, `cosign verify` |

## What "pass" means for each row

Precise enough to argue with:

1. **Labels and cleanup.** After `docker compose down -v`, zero containers, networks or volumes with
   the label remain. Before it, every one of them has it.
2. **Image hygiene.** `.Config.Cmd` is a JSON array whose first element is `node`, not `sh`. No layer
   in `docker history` contains a credential. A `.dockerignore` exists and excludes `node_modules`,
   `.git` and `secrets`.
3. **Data survives.** A job posted before `down` (without `-v`) is readable after `up`. A documented
   `pg_dump` command produces a file, and restoring it into a fresh volume reproduces the job.
4. **Isolation.** The `back` network is `internal: true`. `docker compose port db 5432` returns
   nothing. The proxy's published port is bound to `127.0.0.1`, not `0.0.0.0`.
5. **One command.** `docker compose up -d --wait` returns 0 from a cold start with no manual step,
   and `migrate` shows `exited (0)` while `api` is `healthy`.
6. **The image.** The Dockerfile has at least two `FROM` lines; the base is `name@sha256:…`;
   `command -v npm` inside the running container fails; the image is under 100 MB.
7. **Runtime hardening.** For every service, `docker inspect` reports a non-zero `User`,
   `ReadonlyRootfs: true`, `CapDrop: [ALL]`, `no-new-privileges:true`, a non-zero `Memory` and
   `PidsLimit`, and a `LogConfig` with `max-size`. `docker compose config` contains no password, and
   `/run/secrets/db_password` exists in the database container.
8. **Supply chain.** The resolved `image:` contains `@sha256:`. `imagetools inspect` shows an
   attestation manifest. `cosign verify` exits 0 against the deployed digest, and exits non-zero
   against a tampered one.

## Grading

| Score | Meaning |
| --- | --- |
| 8 / 8 | Every row passes `verify.sh` on a clean machine, from a cold start |
| 6-7 | The stack is production-shaped; the gaps are named in writing with a reason |
| 4-5 | Several weeks' standards are present but not enforced or not checked |
| 0-3 | `verify.sh` does not run, or passes rows it does not actually check |

The last line of that table is the one to take seriously. A `verify.sh` that prints `ok` for a row it
does not test is worse than no script, because it manufactures confidence. Test your checker by
breaking the thing it checks: delete `read_only: true`, run it, and confirm the row goes red.

## Write-up

One page, alongside the code:

- The one row that was hardest, and why.
- Something you chose **not** to do, and the reasoning. ("No multi-arch build: we deploy to one
  amd64 host, and the emulated arm64 build was 14 times slower for a platform nobody runs.")
- A measurement, with the number: image size, cold versus warm build, startup time, or findings
  before and after a base image bump.
- What `verify.sh` does not check, and how you would catch those things instead.
