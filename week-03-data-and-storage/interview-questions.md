# Week 03 Interview Questions - Data and Storage

---

## Level 1 - Junior and mid-level

### Q1. What happens to data written inside a container when the container is removed?

**Short answer**: It is deleted. Data written to the container's own filesystem lives in its writable
layer, which exists only as long as the container does. It survives `stop` and `start`, but not `rm`.

**Deeper explanation**: The container's root filesystem is the image's read-only layers plus one
per-container writable layer, joined by a union filesystem (`overlay2`). `docker rm` deletes that
writable layer. Because every deployment creates a new container, "survives a restart but not a
redeploy" is the practical consequence: stateful data on the writable layer is lost on the first
release.

**Follow-ups**: "How can you see what a container changed?" (`docker diff`.) "Is the image modified?"
(Never.)

---

### Q2. What is the difference between a named volume and a bind mount?

**Short answer**: Docker manages a named volume's location and lifecycle, and you refer to it by name. A
bind mount maps a specific host path that you choose.

**Deeper explanation**: Named volumes are portable across hosts and drivers, populate from image
content when empty, and are the default for data the application owns. Bind mounts depend on the
host's directory layout and ownership, always hide what the image had at that path, and are the
default for files a human edits, such as source code during development. On Docker Desktop they also
differ sharply in performance: bind mounts from the host OS cross a VM boundary and can be two to three
orders of magnitude slower for small-file I/O.

---

### Q3. What is an anonymous volume and how do you end up with one?

**Short answer**: A volume with a random hex ID instead of a name. You get one from `-v /path` with no
source, or automatically when an image declares `VOLUME` and you mount nothing at that path.

**Deeper explanation**: Anonymous volumes survive `docker rm` (without `-v`) as orphans, so a database
started without a volume does persist its data, but somewhere nobody will find it, and the next
container gets a fresh one. They accumulate silently and are what `docker volume prune` removes by
default.

**Follow-ups**: "How do you find them?" (`docker volume ls -f dangling=true`, plus `docker inspect` on
containers to see `.Mounts`.)

---

### Q4. You ran Postgres in Docker, removed the container, started a new one, and the tables are gone. Why?

**Short answer**: No volume was specified at the data path, so the image's `VOLUME` declaration created
an anonymous volume. The new container got a different anonymous volume.

**Deeper explanation**: The data is probably still on disk in the orphaned volume. Recovery is to find
it (`docker volume ls -f dangling=true`, ordered by creation time) and mount it explicitly. Prevention is
a named volume at the documented data path, `/var/lib/postgresql/data` for 16 and 17, or
`/var/lib/postgresql` for 18 and later.

---

### Q5. What does `:ro` do on a mount and when should you use it?

**Short answer**: It mounts read-only. Writes fail with `EROFS`. Use it for anything the container should
consume but never change: configuration, certificates, source code being linted, backup sources.

**Deeper explanation**: It is defence in depth. A compromised or buggy process cannot alter the mounted
data, and in a backup helper container it guarantees the backup cannot damage the original.

---

### Q6. What is a tmpfs mount and what is it for?

**Short answer**: An in-memory filesystem that is never written to disk and disappears when the container
stops. Use it for scratch data and for sensitive temporary files.

**Deeper explanation**: Always set a size, because it consumes memory and counts against the
container's memory limit. Its default mode is `1777`, world-writable like `/tmp`, so set
`uid`/`gid`/`mode` for private data. Combined with `--read-only`, tmpfs is how you grant precise writable
paths to an otherwise immutable container.

---

### Q7. What is the difference between `-v` and `--mount`?

**Short answer**: The same capabilities with different syntax, except for one behaviour: `-v` silently
creates a missing bind-mount source as a directory, and `--mount` returns an error.

**Deeper explanation**: That auto-create behaviour causes the classic bug where
`-v ./config.yml:/etc/app/config.yml` with a typo produces a *directory* named `config.yml` inside the
container. `--mount` is also more explicit and readable (`type=`, `src=`, `dst=`, `readonly`), which is
why it is preferred in scripts and documentation.

---

### Q8. How do you back up a Docker volume?

**Short answer**: Run a throwaway container that mounts the volume read-only plus a destination, and run
an archiving tool: `docker run --rm -v vol:/data:ro -v "$PWD:/backup" alpine tar czf /backup/vol.tgz -C /data .`

**Deeper explanation**: For a database, prefer the database's own logical backup tool (`pg_dump`),
because a file-level copy of a running database can be inconsistent. And a backup is only proven by a
restore: restore into a new volume and check that the application can read and write it.

---

## Level 2 - Senior engineer

### Q9. Explain volume copy-up, and describe two production bugs it causes.

**What a strong answer covers**:

- When an **empty** volume (named or anonymous) is mounted on a path that has content in the image,
  Docker copies that content, with ownership and modes, into the volume before start. Bind mounts never
  do this. `nocopy` disables it.
- **Bug 1: defaults that never arrive.** Version 2 of an image adds a new default config file under a
  volume path. Existing deployments never see it, because their volume is not empty. Copy-up is a
  first-run seed, not a sync.
- **Bug 2: root-owned mountpoints.** If the path does **not** exist in the image, there is nothing to copy
  and Docker creates the mountpoint as `root:root 0755`. A non-root process gets `EACCES`. The fix is to
  create and `chown` the directory in the Dockerfile so that copy-up carries the right owner.
- A strong candidate also mentions the converse: a bind mount on the same path hides the image's files
  entirely, so behaviour changes depending on mount type, which is why dev (bind) and prod (volume) can
  diverge.

---

### Q10. A non-root container works on developers' Windows laptops and fails with `EACCES` in Linux CI. Explain and fix.

**Structured answer**:

1. **Why it differs**: Docker Desktop presents Windows bind mounts through a file-sharing layer that has no
   Unix ownership, so they appear as root-owned with mode `777`, writable by any UID. On Linux, a bind
   mount carries the host directory's real numeric owner, and the container's UID 1000 has no write
   permission on a directory owned by the CI runner's UID.
2. **Confirm**: `docker exec C id` and `docker exec C ls -ldn /path` in both environments. The numbers
   tell the story.
3. **Fix by intent**:
   - If the data is application-owned, use a named volume and prepare the directory in the Dockerfile.
   - If the files must be owned by the host user (generated code, test reports), run as that UID:
     `--user "$(id -u):$(id -g)"`.
   - If a volume already exists with the wrong owner, run a one-off `chown` step.
4. **Reject** `--user root` and `chmod 777`. One discards the image's privilege boundary; the other
   grants write to everything.
5. **Prevent**: run the same container tests on Linux in CI before merge, so a laptop-only pass is caught.

**What the interviewer is testing**: Whether you reason in numeric UIDs and know that Docker Desktop
hides the problem.

---

### Q11. How do you run a database in containers safely?

**Answer**: Containers are not the risk; the storage contract is. Cover:

- **A named volume at the documented data path**, verified with `docker inspect .Mounts`. Not the writable
  layer, not an anonymous volume.
- **Know the init semantics**: `POSTGRES_PASSWORD` and init scripts run once, on an empty directory.
  Credential rotation is a SQL operation, not an environment change.
- **Pin the major version**, because a major upgrade is a data migration (`pg_upgrade` or dump/restore),
  not a tag bump. Postgres 18 even changed the data path layout.
- **Backups with tested restores**: logical dumps on a schedule, stored off-host, with a restore drill.
  Define RPO and RTO.
- **Resources and shutdown**: memory limits sized from measurement, and a stop grace period long enough
  for a clean checkpoint. A database killed with `SIGKILL` has to run crash recovery on the next start.
- **Storage performance**: a local volume on a real disk, not a bind mount through a VM file share or a
  network filesystem with weak locking semantics.

A senior answer also says when *not* to: for production data at scale, a managed database (RDS, Cloud
SQL, Azure Database) usually beats a self-run container on backups, failover, patching and point-in-time
recovery. The container is excellent for development, CI and small self-hosted deployments.

---

### Q12. Why is `tar` of a running database's data directory not a reliable backup?

**Answer**: A database keeps its state across many files (heap files, indexes, write-ahead log, control
files) and changes several of them in one transaction. A file-level copy taken while it runs captures
different files at different moments, so it can be internally inconsistent: it may fail to start, or
start with corruption that surfaces later.

Correct options: a **logical dump** (`pg_dump`), consistent by design through a snapshot and portable
across versions; a **cold copy** with the database stopped; the database's **online physical backup**
(`pg_basebackup` plus WAL archiving for point-in-time recovery); or a **crash-consistent block snapshot**,
which captures the whole volume atomically so recovery behaves like recovery from a power cut.

---

### Q13. Your team's development loop in Docker on Windows is slow and the dev server does not reload. Diagnose it.

**Answer**:

- **Slow**: the project is bind-mounted from the Windows filesystem. Every file operation crosses the VM
  boundary through a 9P file server. Measured for this course: 3,000 small-file writes took about 50 ms on
  a volume against 14 to 24 seconds on the bind mount, and `npm ci` took twice as long.
- **No reload**: file-change events from the Windows side are not delivered into the Linux VM, so
  inotify-based watchers (`node --watch`, webpack, Vite) never see the save.
- **Fixes, best first**: clone the project into the WSL 2 filesystem and bind-mount from there (native
  speed, working events); keep `node_modules` and build caches in named volumes; use Compose
  `develop.watch` to sync changes through the API; and only as a fallback use polling watchers, at a CPU
  cost.

**What the interviewer is testing**: Measuring before tuning, and understanding that Docker Desktop is a VM.

---

### Q14. How would you migrate a volume's data to another host?

**Answer**: Pick based on size and downtime tolerance.

- **Small or stoppable**: stop writers, `tar` the volume in a helper container, transfer the archive
  (`scp`, object storage), restore into a new volume on the target, verify, then switch over. Streaming
  is possible too:
  `docker run --rm -v vol:/d:ro alpine tar cz -C /d . | ssh target 'docker run --rm -i -v vol:/d alpine tar xz -C /d'`.
- **Databases**: use replication or dump/restore rather than files, so the target is consistent and can
  even be a different major version.
- **Large**: use storage-level features: volume driver plugins backed by network or cloud block storage,
  snapshots, or `rsync` with a final short-downtime delta pass.
- **Always**: verify checksums or row counts, keep the source read-only until the target is proven, and
  have a rollback.

---

### Q15. When is it appropriate to put `VOLUME` in a Dockerfile?

**Answer**: Rarely, for application images. It creates an anonymous volume for every container that does
not mount that path, which accumulates invisible disk usage. Child images cannot remove the declaration,
and later build steps' changes to that path are not reliably preserved.

It is defensible in images for stateful infrastructure (databases, message brokers) as a safety net, so
that a careless `docker run` does not put data in the writable layer. For everything else, declare
storage at run time with `-v` or Compose `volumes:`, where it is visible in review and deliberate.

---

## Level 3 - Architect and staff

### Q16. Design the storage strategy for a platform running 200 containerised services, about 20 of them stateful.

**Framing**: The goal is to make stateless the default, and to make stateful workloads boring and
recoverable.

A strong answer covers:

1. **Classify state.** Most "stateful" services are really stateless services with a database. Push state
   into managed data services wherever the cost is justified. The remaining self-hosted state gets an
   explicit owner.
2. **Storage classes, not ad-hoc mounts.** A small catalogue (fast local SSD for databases, replicated
   network block storage for single-writer stateful apps, shared file storage only where multiple writers
   genuinely need it) with documented performance and durability.
3. **Backups as a platform capability.** Scheduled, encrypted, off-site, with retention policies and
   **automated restore tests** that report a pass or fail. An untested backup is reported as a risk, not a
   control.
4. **RPO and RTO per service**, agreed with the business. That decides between nightly dumps, continuous
   WAL archiving, and replicas.
5. **Lifecycle and cost**: labels on every volume (owner, service, environment), orphan detection, and
   alerts on growth. Orphaned anonymous volumes are a real cost line at scale.
6. **Security**: encryption at rest, least-privilege access to backup storage (writers cannot delete, for
   ransomware resilience), and non-root containers with ownership prepared in images.
7. **Golden paths**: templates that get the data path, volume type, backup sidecar and restore runbook
   right by default.

**The architect-level signal**: talking about restore testing and RPO/RTO, rather than which volume
driver to use.

---

### Q17. A developer deleted a production volume with `docker volume prune --all`. Walk through the incident and the systemic fixes.

**Answer**:

- **Immediate**: stop further writes and changes on the host. Restore from the most recent backup into a
  new volume, verify it, and repoint the service. Quantify the loss window against the RPO.
- **If there is no backup**: check for orphaned or renamed volumes, storage-level snapshots, replicas, and
  data that can be re-derived from upstream systems. Communicate clearly about what is unrecoverable.
- **Root cause is not "the developer"**: a human had interactive, destructive access to a production
  host, there was no guard on bulk deletion, and recovery depended on a backup nobody had verified.
- **Systemic fixes**:
  - No interactive production shells as a normal workflow; changes through reviewed automation.
  - Volumes labelled and protected; cleanup jobs that delete only by explicit label and age, with a dry run.
  - Backups with immutable or append-only retention, plus monitored restore tests.
  - Separate production from development hosts, so dev cleanup habits never touch prod.
- **Blameless write-up** focused on the controls that failed.

---

### Q18. How do you make backups trustworthy, rather than merely present?

**Answer**: Treat backup as a system with measurable outputs.

1. **Restore is the test.** Automate a periodic restore of every critical dataset into an isolated
   environment, run integrity checks (row counts, checksums, application-level smoke queries), and
   publish the result. A dashboard of "last successful restore" per dataset is the real metric.
2. **Consistency by construction**: application-aware backups (dump tools, snapshot coordination), not
   file copies of live data.
3. **The 3-2-1 rule, plus immutability**: three copies, two media, one off-site, with at least one copy
   that the production credentials cannot delete or encrypt.
4. **Security**: encrypt backups, manage the keys separately from the data, and know that a backup is a
   full copy of sensitive data subject to the same access and retention rules as production.
5. **Measured RTO**: time the restore drills. If restoring takes six hours and the RTO is one, the plan is
   fiction, and the answer may be replicas instead of backups.
6. **Ownership and runbooks**: every dataset has an owner and a restore runbook that someone other than
   its author has executed.

**The staff-level framing**: the organisation does not want backups, it wants a known, tested recovery
time and loss window for each dataset, and the engineering work is making those numbers true and visible.
