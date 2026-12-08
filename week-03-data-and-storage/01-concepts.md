# Week 03 Concepts - Data and Storage

## 1. In plain English: a container is a hotel room

When you check into a hotel room you can rearrange the furniture, leave clothes on the chair and write
notes on the hotel pad. Go out for dinner and come back: everything is where you left it. That is
`docker stop` followed by `docker start`.

Check out, and housekeeping resets the room to exactly how the hotel designed it. Your notes are in the
bin. The next guest, even if it is you again under the same name, gets a fresh room. That is `docker rm`
followed by `docker run`.

Nobody sensible keeps their passport in a hotel room they intend to leave. They put it in a **storage
locker** that belongs to them, not to the room, and they take the key to whichever room they stay in
next. That locker is a **volume**.

Three sentences carry the whole week:

> 1. **Anything written inside the container itself lives exactly as long as the container.**
> 2. **Anything that must outlive the container goes in a volume.**
> 3. **A volume is storage, not a backup.** Deleting it, or corrupting it, loses the data just as surely.

## 2. In plain English: three ways to give a container storage

| Type | Analogy | Who decides where the data lives | Typical use |
| --- | --- | --- | --- |
| **Named volume** | A storage locker the hotel manages for you; you only know its number | Docker | Databases, uploads, anything that must persist |
| **Bind mount** | You bring your own suitcase and open it in the room | You, as a host path | Source code during development, config files |
| **tmpfs mount** | A whiteboard: fast, and wiped when you leave | Memory | Scratch space, sensitive temp files, read-only containers |

The rule of thumb that works 90 percent of the time: **named volumes for data the application owns, bind
mounts for files a human edits, tmpfs for things that must never touch disk.**

## 3. Mental model: what a container's filesystem actually is

```mermaid
graph TB
    subgraph view ["What the process sees as /"]
        app["/app (from the image)"]
        data["/data"]
        tmp["/tmp/scratch"]
        src["/src"]
    end
    subgraph storage [Where the bytes really live]
        layers["Image layers: read-only, shared by every container from this image"]
        rw["Writable layer: per container, deleted by docker rm"]
        vol["Named volume: /var/lib/docker/volumes/NAME/_data, independent lifecycle"]
        mem["tmpfs: RAM, gone when the container stops"]
        host["Host directory: whatever path you gave"]
    end
    app --> layers
    app -. "copy-up on first write" .-> rw
    data --> vol
    tmp --> mem
    src --> host
```

Three things to take from this:

1. **The root filesystem is a stack.** Read-only image layers at the bottom, one thin writable layer per
   container on top, unioned by a storage driver (`overlay2` on almost every modern Linux host).
2. **A mount replaces a directory.** Whatever the image had at that path is hidden while the mount is in
   place. There is one exception, the volume copy-up in section 5, and it trips people up in both
   directions.
3. **Each storage type has its own lifecycle.** The writable layer dies with the container; a named volume
   lives until someone deletes it; tmpfs dies when the container stops; a bind mount is the host's
   business.

## 4. Technically speaking: the writable layer

When a container modifies a file that came from the image, the storage driver first **copies the whole
file up** into the container's writable layer, then modifies the copy. This is copy-on-write. It has
three consequences worth knowing:

- **It is invisible to the image.** The image is never modified. `docker diff CONTAINER` lists exactly
  what the container has added (`A`), changed (`C`) or deleted (`D`) relative to its image.
- **It is slow for heavy writers.** Copying a 2 GB database file up before its first write is expensive,
  and every write afterwards goes through the overlay filesystem. Databases on the writable layer are
  both non-persistent *and* slower than on a volume.
- **It is per container.** Two containers from the same image have two independent writable layers.

### What survives what

| Action | Writable layer | Named volume | Anonymous volume | tmpfs |
| --- | --- | --- | --- | --- |
| `docker stop` then `docker start` | kept | kept | kept | **lost** |
| `docker restart`, or a crash with a restart policy | kept | kept | kept | **lost** |
| `docker rm` | **lost** | kept | kept, now orphaned | lost |
| `docker rm -v` | **lost** | kept | **deleted** | lost |
| `docker run --rm` exits | **lost** | kept | **deleted** | lost |
| `docker volume rm NAME` | n/a | **deleted** | n/a | n/a |
| Image rebuilt and container recreated | **lost** | kept | depends how it was created | lost |

The last row is the one that matters in practice. **Every deployment recreates the container.** If you
store state in the writable layer, your first deploy is also your first data loss.

## 5. Technically speaking: named volumes

```bash
docker volume create notes-data
docker run -d --name notes -v notes-data:/data week03-notes:1.0
docker volume inspect notes-data
```

```json
{
  "Driver": "local",
  "Mountpoint": "/var/lib/docker/volumes/notes-data/_data",
  "Name": "notes-data",
  "Scope": "local"
}
```

- **Docker owns the location.** On Linux, `Mountpoint` is a real path on the host. On Docker Desktop
  (Windows and macOS) it is a path inside the Linux VM Docker runs in, so you cannot open it in
  Explorer or Finder. Inspect volume contents with a throwaway container instead:
  `docker run --rm -v notes-data:/v alpine ls -la /v`.
- **The lifecycle is independent.** No container command deletes a named volume. Only
  `docker volume rm`, `docker volume prune --all`, or `docker compose down -v` (Week 05) do.
- **`-v` auto-creates.** `docker run -v typo-name:/data` silently creates a brand-new empty volume called
  `typo-name`. A misspelt volume name in a deploy script looks exactly like total data loss, while the
  real data sits untouched in the correctly spelt volume.
- **Drivers are pluggable.** The `local` driver can also mount NFS or CIFS shares via `--opt`. Plugins
  exist for cloud block storage. The `docker run` side does not change, which is the point of the
  abstraction.

### Copy-up: an empty volume is populated from the image

When you mount an **empty** named volume onto a directory that **already has content in the image**,
Docker copies the image's content, including ownership and permissions, into the volume before the
container starts. Exercise 1 shows this: the image's `/data/IMAGE_SEED.txt` appears inside a freshly
created volume.

The rules, because each one causes a real bug:

| Situation | Copy-up? |
| --- | --- |
| Named or anonymous volume, empty, image has content at that path | **Yes**, once |
| Volume already contains anything | **No.** New files in a newer image never appear |
| Bind mount | **Never.** The host directory hides the image content |
| Volume mounted with `nocopy` (`-v vol:/data:nocopy`) | No |
| Path does not exist in the image | Nothing to copy; Docker creates the mountpoint **owned by root** |

The second row is a classic. A team ships version 2 of an image with new default config files in
`/etc/app`, which is a volume. Existing installations never see them, because the volume was populated
from version 1 and is no longer empty. Copy-up is a first-run convenience, not a sync mechanism.

The last row is the root cause of exercise 4's permission errors.

## 6. Technically speaking: anonymous volumes and the `VOLUME` instruction

An **anonymous volume** is a named volume whose name is a random 64-character hex ID. You get one when
you write `-v /data` (container path only), and, importantly, **whenever an image declares `VOLUME` and
you do not mount anything at that path**.

```bash
docker image inspect -f '{{json .Config.Volumes}}' postgres:16-alpine
# {"/var/lib/postgresql/data":{}}
```

That is why this sequence does not do what people think:

```bash
docker run -d --name pg -e POSTGRES_PASSWORD=x postgres:16-alpine
# ... create tables ...
docker rm -f pg
docker run -d --name pg -e POSTGRES_PASSWORD=x postgres:16-alpine
# the tables are gone
```

The data was not in the writable layer. It went into an anonymous volume, which `docker rm` (without
`-v`) left behind as an orphan. The new container got a *new* anonymous volume. The data still exists,
under a hex ID nobody will recognise, consuming disk until someone prunes it. Exercise 2 reproduces this.

### Why you should rarely write `VOLUME` in your own Dockerfiles

- Every `docker run` without an explicit mount silently creates another anonymous volume, so disk usage
  grows with every container, invisible in `docker ps`.
- Child images cannot undo it. There is no `UNVOLUME` instruction.
- Changes made to that path by later build steps are not reliably kept. The Dockerfile reference warns
  that changes to a volume directory after the `VOLUME` declaration may be discarded.

Declaring storage is the runtime's job, through `-v` or Compose `volumes:`, where it is visible and
deliberate. Official database images use `VOLUME` as a safety net so that data is at least not in the
writable layer. Your application images rarely need it.

### Postgres 18 moved the goalposts

```bash
docker image inspect -f '{{json .Config.Volumes}}' postgres:16-alpine    # {"/var/lib/postgresql/data":{}}
docker image inspect -f '{{json .Config.Volumes}}' postgres:18-alpine    # {"/var/lib/postgresql":{}}
docker run --rm postgres:18-alpine printenv PGDATA                       # /var/lib/postgresql/18/docker
```

From version 18 the official image declares the volume at `/var/lib/postgresql` and keeps data in a
version-specific subdirectory, so that `pg_upgrade --link` can work within one mount. A 16 or 17 setup
that mounts at `/var/lib/postgresql/data` and is bumped to 18 does not quietly start empty: the
entrypoint refuses to start and prints an explanation. Read release notes for stateful images before
changing the tag. "It is only a version bump" is how databases get lost.

## 7. Technically speaking: bind mounts

```bash
docker run -v "$(pwd)/src:/app/src" ...                         # bash
docker run -v "${PWD}\src:/app/src" ...                         # PowerShell
docker run --mount type=bind,src="$(pwd)/src",dst=/app/src,readonly ...
```

- **The host path hides the image content.** No copy-up, ever. Bind-mount a project directory over `/app`
  and the image's `/app/node_modules` vanishes, which is exercise 3's first bug.
- **Ownership is numeric.** The container sees the host's UIDs and GIDs as raw numbers. There is no name
  mapping. A file owned by host UID 1001 is owned by "whoever is UID 1001 in the container", which may be
  nobody.
- **`-v` and `--mount` differ on a missing source.** With `-v`, a host path that does not exist is
  created as an empty directory owned by root, which is how `-v ./config.yaml:/etc/app/config.yaml`
  with a typo produces a *directory* called `config.yaml`. With `--mount`, a missing source is an
  error. Prefer `--mount` in scripts, where failing loudly is a feature.
- **`readonly`/`:ro` is cheap insurance** for anything the container should only read: config, certs,
  source code mounted into a linter.

### Bind mounts on Docker Desktop are a different animal

On Linux, a bind mount is a kernel feature with essentially native speed. On Docker Desktop, containers
run inside a Linux VM and your Windows or macOS files are on the other side of a VM boundary. Docker
bridges the gap with a file-sharing protocol, and you pay for it in three ways. All three were measured
for this course on Docker Desktop with the WSL 2 backend (exercise 3):

| Effect | What happened | Why |
| --- | --- | --- |
| **Speed** | 3,000 small-file writes: 30 to 50 ms on a named volume, 14 to 24 s on a bind mount from `C:\` | Every file operation crosses the VM boundary through a 9P file server |
| **File events** | `node --watch` never restarted after a file was edited on Windows. An edit made from *inside* the container restarted it instantly | inotify events are not delivered for changes made on the Windows side of that mount |
| **Permissions** | The mount appeared as `drwxrwxrwx root root`, writable by any UID | The Windows filesystem has no Unix owners, so it is presented as world-writable |

The permission row is the dangerous one, because it hides bugs. A non-root image that writes to a bind
mount works perfectly on a Windows laptop and fails with `EACCES` on the Linux CI runner or server.
"Works on my machine" is back, this time caused by the filesystem.

The fixes, in order of preference:

1. **Keep the project inside the WSL 2 filesystem** (`\\wsl$\Ubuntu\home\you\project`, or clone from a
   WSL shell). Bind mounts from there are native Linux mounts: fast, with working file events and real
   ownership. Docker's own WSL best-practices page recommends exactly this.
2. **Use a named volume for anything heavy** that you do not need to edit: `node_modules`, build output,
   caches, database files.
3. **Use Compose `develop.watch`** (Week 05), which syncs files into the container through the Docker API
   rather than depending on file events crossing the VM boundary.
4. As a last resort, a polling watcher (for example `nodemon --legacy-watch`), which works everywhere and
   costs CPU.

## 8. Technically speaking: tmpfs mounts

```bash
docker run --tmpfs /scratch ...
docker run --mount type=tmpfs,dst=/scratch,tmpfs-size=16m,tmpfs-mode=0700 ...
docker run --tmpfs /data:rw,size=16m,uid=1000,gid=1000,mode=0700 ...
```

- Lives in memory, counts against the container's memory limit, and disappears when the container
  stops. It never touches the host disk, which makes it the right place for decrypted secrets, session
  files and scratch space for one-off computation.
- **Always set a size.** An unbounded tmpfs is unbounded memory consumption.
- **The default mode is `1777`** (world-writable, sticky), the same as `/tmp`. Set `uid`, `gid` and
  `mode` when only the application user should read it.
- Linux containers only.

Its most important use is a preview of Week 07. A container started with `--read-only` cannot write
anywhere on its root filesystem, which removes a whole class of attacks. You then grant writes back
deliberately, path by path, using volumes for data that must persist and tmpfs for data that must not.

## 9. Technically speaking: permissions, the bug everyone hits

A non-root process (this week's image runs as `node`, UID 1000) can write to a mounted directory only if
that UID or its group has write permission on it. Where the mountpoint's ownership comes from:

| Mount | Owner of the mountpoint |
| --- | --- |
| Named volume, path exists in image | Copied from the image (copy-up), so it is correct **if the Dockerfile set it** |
| Named volume, path not in image | `root:root 0755`, so a non-root process gets `EACCES` |
| Bind mount on Linux | The host directory's real owner, numerically |
| Bind mount on Docker Desktop | Presented as root with `777`, so everything is writable |
| tmpfs | `root:root 1777` unless you pass `uid`/`gid`/`mode` |

### Fixes, ranked

1. **Prepare the directory in the image.** `RUN mkdir -p /data && chown node:node /data` before
   `USER node`. Copy-up then gives every new volume the right owner, with no runtime step. This is why
   this week's Dockerfile does it.
2. **Run as the matching UID** for bind mounts on Linux: `--user "$(id -u):$(id -g)"`. Correct for
   development tooling that writes files you want to own on the host.
3. **A one-off init step** that `chown`s the volume as root before the app starts
   (`docker run --rm -v vol:/data alpine chown 1000:1000 /data`, or a Compose service that runs first).
   Correct for volumes that already exist with the wrong owner.
4. **`--user root`**. It "works", and it discards the protection the image author chose. It also creates
   files owned by root, so the next non-root run fails on *those* files: exercise 5 shows `/health`
   reporting ok while every write returns `EACCES`.
5. **`chmod 777`**. Never. It grants write access to every process and user that can see the path.

Two related host-level features to know by name: **user namespace remapping** (`userns-remap`), which maps
container root to an unprivileged host UID, and **rootless Docker**, which runs the whole daemon as an
ordinary user. Both shift UIDs, so bind-mount ownership looks different under them. On SELinux hosts
(Fedora, RHEL), bind mounts also need a relabel suffix, `:z` (shared) or `:Z` (private), or the
container is denied access regardless of Unix permissions.

## 10. Technically speaking: databases in containers

Running a database in a container is fine. Running one *without understanding its storage contract* is
how data is lost. For every stateful image, know four things before you start it:

| Question | Postgres 16 | Postgres 18 | MySQL 8 | MongoDB 7 | Redis 7 |
| --- | --- | --- | --- | --- | --- |
| Data path to mount | `/var/lib/postgresql/data` | `/var/lib/postgresql` | `/var/lib/mysql` | `/data/db` | `/data` |
| Declares `VOLUME`? | Yes | Yes | Yes | Yes (`/data/db`, `/data/configdb`) | Yes |
| Init env vars applied | Only on an empty data dir | Same | Same | Same | n/a |
| Major upgrade | `pg_upgrade` or dump/restore | Same | In-place supported with care | Follow FCV steps | Usually compatible |

The "only on an empty data dir" row deserves emphasis, because exercise 2 reproduces it exactly:

```
PostgreSQL Database directory appears to contain a database; Skipping initialization
```

`POSTGRES_PASSWORD`, `POSTGRES_USER`, `POSTGRES_DB` and the scripts in `/docker-entrypoint-initdb.d/`
are used **once**, by `initdb`, when the volume is empty. Change `POSTGRES_PASSWORD` later and nothing
happens: the old password keeps working, the new one is rejected, and many hours are spent on what looks
like an authentication bug. To change the password, run `ALTER USER` inside the database.

## 11. Technically speaking: backups, and why a volume is not one

A volume protects data from **container** deletion. It does nothing for: `docker volume rm`, a bad
migration, ransomware on the host, a dead disk, or `rm -rf` inside the container. Those need backups:
copies that live somewhere else, taken on a schedule, **that have been restored at least once**.

### Volume-level backup: a helper container with `tar`

```bash
docker run --rm \
  -v notes-data:/data:ro \
  -v "$(pwd)/backups:/backup" \
  alpine tar czf /backup/notes-data.tgz -C /data .
```

The pattern is: mount the volume read-only, mount a host directory for output, and run a tool. It works
with any tool (`tar`, `restic`, `rclone`, `aws s3 cp`) and any volume driver, because it goes through the
container's view of the data. It also preserves numeric ownership, so the restored volume is usable by
the same non-root UID (exercise 5 verifies this).

### Consistency: file copies of live databases are not backups

A database writes to many files, and an in-flight transaction touches several of them. A `tar` running
at the same time captures some files before a write and some after, producing a copy that may not start,
or that starts with silently inconsistent data. Two correct options:

1. **Logical backup with the database's own tool**: `pg_dump`, `mysqldump`, `mongodump`. Consistent by
   design, portable across major versions, and usually small. The default choice.
2. **Physical backup with the database stopped**, or with the database's own online backup mode
   (`pg_basebackup`) or a filesystem snapshot that is crash-consistent. Necessary for very large
   databases, and more work to get right.

### Restore is the product

Nobody needs backups. People need **restores**. A backup that has never been restored is a hypothesis.
The two numbers that define a backup strategy:

- **RPO (recovery point objective)**: how much data you can afford to lose. Nightly backups mean an RPO
  of up to 24 hours.
- **RTO (recovery time objective)**: how long you can afford to be down while restoring.

### A Windows-specific trap

```powershell
docker exec pg pg_dump -Fc postgres > app.dump        # Windows PowerShell 5.1: CORRUPT
```

Windows PowerShell 5.1 treats native command output as text and re-encodes it as UTF-16 when
redirecting. A binary dump of 1,446 bytes became 2,942 bytes and `pg_restore` rejected it as not a valid
archive. Write the file inside the container and copy it out with `docker cp`, or use a bind mount, or
use bash.

## 12. Technically speaking: disk usage and cleanup

```bash
docker system df            # summary: images, containers, volumes, build cache
docker system df -v         # per volume, with size and how many containers use it
docker volume ls -f dangling=true    # volumes not referenced by any container
```

Read the `dangling` filter carefully: it means "no container references this volume", which includes
**named volumes for a project whose containers are currently removed**. It does not mean "unwanted".

| Command | What it deletes |
| --- | --- |
| `docker volume rm NAME` | Exactly that volume (refuses if a container uses it) |
| `docker volume prune` | Unused **anonymous** volumes only (Docker Engine 23 and later) |
| `docker volume prune --all` | **Every** unused volume, named ones included |
| `docker system prune --volumes` | Unused containers, networks, images, and anonymous volumes |

Behaviour changed in Engine 23: before it, `docker volume prune` also deleted unused *named* volumes. Old
blog posts and scripts assume the old behaviour. Either way, **a prune command is a deletion of things
you have not listed**. On any machine that holds data you care about, delete by explicit name or by
label instead:

```bash
docker volume create --label course=docker-practice notes-data
docker volume ls -q -f label=course=docker-practice      # review the list first
docker volume rm $(docker volume ls -q -f label=course=docker-practice)
```

## 13. Common pitfalls

**"My Postgres data disappeared after `docker rm`."**
No `-v` was given, so the image's `VOLUME` created an anonymous volume, and the new container got a new
one. Find the orphan with `docker volume ls -f dangling=true`, and use a named volume from now on.

**"I changed `POSTGRES_PASSWORD` and now nothing can log in."**
Init variables apply only to an empty data directory. The old password is still the password.

**"The volume is mounted but the data still is not persisting."**
Wrong path. `-v pgdata:/var/lib/postgres` mounts a volume nowhere useful, while the database writes to
`/var/lib/postgresql/data`, which the image's `VOLUME` quietly sends to an anonymous volume.
`docker inspect -f '{{json .Mounts}}'` shows both mounts.

**"`Error: Cannot find module 'pino'` as soon as I bind-mount my project."**
The bind mount hid the image's `node_modules`. Mount only the source directory, or put an anonymous or
named volume over `/app/node_modules`.

**"`EACCES: permission denied` on Linux, works on my Windows laptop."**
Docker Desktop presents Windows bind mounts as world-writable. Linux does not. Fix ownership properly
(section 9) rather than reaching for `--user root`.

**"`-v ./config.yaml:/etc/app/config.yaml` created a directory."**
The host file did not exist, so `-v` created a directory with that name. Use `--mount`, which errors.

**"My dev server does not reload when I save."**
Bind mount from the Windows filesystem: file events do not cross the VM boundary. Move the project into
WSL 2, or use Compose watch.

**"The new image's default config files never showed up."**
Copy-up only populates an *empty* volume.

**"I ran `docker volume prune` and a project's data is gone."**
Either an old engine, `--all`, or data that lived in an anonymous volume. Label volumes, delete by name,
and keep backups.

## 14. Self-check questions

1. What survives `docker stop` and `docker start`, and what survives `docker rm`?
2. Why does `docker run postgres` without `-v` not keep data in the writable layer, and where does it go?
3. An empty named volume is mounted at `/data`. The image has files in `/data`. What does the container see?
   What if the volume is not empty?
4. Give two differences between a bind mount and a named volume.
5. Why does a non-root container get `EACCES` writing to a volume mounted at a path that is not in the image?
6. Rank four fixes for a permission error, and say why `--user root` is near the bottom.
7. Why did changing `POSTGRES_PASSWORD` not change the password?
8. Why is `tar` of a running database's data directory not a reliable backup? What should you use instead?
9. What does `docker volume prune` delete on a current engine, and what does `--all` add?
10. Name three ways a Windows bind mount on Docker Desktop behaves differently from a Linux bind mount.

## 15. Where this goes next

Week 04 connects containers to each other. You used a user-defined network once this week, so that a
`psql` client container could reach Postgres by name; next week explains why that works and why the
default network would not have allowed it. Week 05 turns the volume and network flags from both weeks
into a Compose file. Week 07 returns to `--read-only` and tmpfs as security controls.

---

Resources: [02-resources.md](02-resources.md) | Commands: [03-cheatsheet.md](03-cheatsheet.md) |
Practice: [exercises/](exercises/) | Interview prep: [interview-questions.md](interview-questions.md)
