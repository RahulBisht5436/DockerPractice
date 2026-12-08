# Exercise 2 - Explanation

Each of these is a real, recurring production incident. They share a root cause: **the operator did not
know the image's storage contract.** For any stateful image, know its data path, whether it declares
`VOLUME`, and which settings apply only at initialisation, before you run it anywhere that matters.

## Part A: the anonymous-volume trap

```
volume 22a6c72fc8425d6bc1903b56f3829dbc1050b4dc64fa9f65174e55a8e57e7078 -> /var/lib/postgresql/data
...
ERROR:  relation "orders" does not exist
```

**Root cause in one sentence**: with no `-v`, the image's `VOLUME /var/lib/postgresql/data` gave the
first container an anonymous volume, `docker rm` without `-v` left it behind, and the second container
received a new, empty anonymous volume.

The data was never in the writable layer, and it was not deleted. It sat in an orphaned volume with a
64-character name, listed under `docker volume ls -f dangling=true`. In a real incident that is your
recovery path: find the orphan (`docker volume inspect` shows `CreatedAt`), and mount it explicitly by ID
into a new container.

Two lessons about anonymous volumes in general:

- `docker rm -v` and `docker run --rm` delete a container's anonymous volumes. Plain `docker rm` does not.
  So the same "throwaway" database leaks disk on every run unless you use one of those.
- On the run captured for this course, `docker volume ls -f dangling=true` also listed a dozen **named**
  volumes belonging to other projects whose containers were stopped and removed. "Dangling" means "no
  container references it", not "garbage". Read the list before you delete from it.

**Prevention**: always a named volume at the documented path.

## Part B: the password trap

```
PostgreSQL Database directory appears to contain a database; Skipping initialization
second-pass -> FATAL:  password authentication failed for user "postgres"
first-pass  -> ok
```

**Root cause in one sentence**: `POSTGRES_PASSWORD` is only read by the entrypoint's `initdb` step, which
runs only when the data directory is empty; on an existing volume it is skipped, so the password stored
in the database is still the original one.

This costs teams hours, because every surface clue points to authentication: the env var is visibly
correct in `docker inspect`, the client is configured correctly, and the server rejects it. The log line
above is the only direct evidence, and it is printed once at startup among dozens of others.

The same rule covers `POSTGRES_USER`, `POSTGRES_DB`, `POSTGRES_INITDB_ARGS` and everything in
`/docker-entrypoint-initdb.d/`. Init scripts that "stopped working" have usually not stopped working; the
volume already existed.

**Correct password change**: `ALTER USER postgres PASSWORD '...'` inside the database, then update the
clients. For credential rotation, that is a SQL operation, not a deployment variable.

### Why a separate client container on a network

Inside the Postgres container, `psql` connects over a local Unix socket, which the image configures as
`trust`, so **no password is checked at all**. Testing passwords from inside the server container proves
nothing. A second container connects over TCP, which goes through password authentication like a real
application does. The user-defined network `w3net` is what lets the client reach the server by the name
`pg`. Week 04 explains why that needs a user-defined network.

## Part C: the wrong-path trap

```
volume pgwrong                     -> /var/lib/postgres
volume 2cc8dc5735bf63ce63e8f046... -> /var/lib/postgresql/data
pgwrong size: 4.0K
```

**Root cause in one sentence**: the named volume was mounted at a path Postgres does not use, so the
database wrote to its real data path, which the image's `VOLUME` routed to an anonymous volume.

This is the most dangerous of the three, because **everything looks correct**. There is a named volume in
the run command, the database works, and data survives `stop` and `start`, and even a `docker restart`.
The loss happens on the first redeploy, possibly weeks later, by which time nobody connects it to the
original typo.

**Prevention**: after starting any stateful container, check `docker inspect -f '{{json .Mounts}}'`.
**Exactly one mount should cover the data path, and it should have the name you chose.** A second,
anonymous mount at the real data path is the signature of this bug. It takes five seconds, and it is
worth making it a standard step in your runbooks.

## Part D: Postgres 18

```
postgres:16-alpine  Volumes={"/var/lib/postgresql/data":{}}  PGDATA=/var/lib/postgresql/data
postgres:18-alpine  Volumes={"/var/lib/postgresql":{}}       PGDATA=/var/lib/postgresql/18/docker
```

With a volume at the old path, the 18 container exits with status 1 and prints a long explanation
recommending a single mount at `/var/lib/postgresql`. The motivation is upgrades: with data in a
version-specific subdirectory under one mount, `pg_upgrade --link` can run between two version
directories on the same filesystem.

What happens to a team that bumps `16` to `18` in a deploy file:

- With the volume at `/var/lib/postgresql/data` and existing 16 data: the server **refuses to start**.
  This is the good outcome. It is loud.
- Even with the mount moved correctly: a 16 data directory cannot be opened by an 18 server. A major
  version upgrade is a **data migration** (`pg_upgrade`, or dump and restore), not an image tag change.

The general rule: **for stateful images, a major version bump is a change request with a migration
plan, not a dependency update.** Automated dependency bots (Week 06) should be configured to only bump
patch versions of database images.

## Common mistakes

| Mistake | Symptom | Prevention |
| --- | --- | --- |
| No `-v` for a database | Data gone after recreate | Named volume at the documented path |
| `docker rm` without `-v` in scripts | Disk slowly fills with orphans | `docker rm -v` or `run --rm` for throwaway containers |
| Changing `POSTGRES_PASSWORD` to rotate credentials | Auth failures | `ALTER USER` in SQL |
| Testing auth from inside the DB container | False confidence (socket auth is `trust`) | Test over TCP from another container |
| Wrong mount path | Data lost on first redeploy | Check `.Mounts` after every first start |
| Bumping a database major version tag | Startup failure or incompatibility | Treat it as a migration |
