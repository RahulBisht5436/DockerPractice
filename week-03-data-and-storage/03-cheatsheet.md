# Week 03 Cheatsheet - Volumes, Mounts and Backups

## Mount syntax side by side

```bash
# Named volume
-v notes-data:/data
--mount type=volume,src=notes-data,dst=/data

# Named volume, read-only
-v notes-data:/data:ro
--mount type=volume,src=notes-data,dst=/data,readonly

# Named volume, skip copy-up from the image
-v notes-data:/data:nocopy
--mount type=volume,src=notes-data,dst=/data,volume-nocopy

# Anonymous volume (container path only)
-v /app/node_modules
--mount type=volume,dst=/app/node_modules

# Bind mount (bash / PowerShell)
-v "$(pwd)/src:/app/src"
-v "${PWD}\src:/app/src"
--mount type=bind,src="$(pwd)/src",dst=/app/src,readonly

# tmpfs
--tmpfs /scratch:rw,size=16m,mode=0700
--mount type=tmpfs,dst=/scratch,tmpfs-size=16m,tmpfs-mode=0700
```

`-v` versus `--mount`: same features, but **`-v` auto-creates a missing bind source as a root-owned
directory, and `--mount` fails instead.** Use `--mount` in scripts.

## Which mount do I want?

| Need | Use |
| --- | --- |
| Database files, uploads, anything the app owns that must persist | Named volume |
| Source code I edit while the container runs | Bind mount (from the WSL 2 filesystem on Windows) |
| Config file or certificate the container only reads | Bind mount, `readonly` |
| `node_modules`, build caches, heavy small-file I/O on Docker Desktop | Named or anonymous volume |
| Scratch space, decrypted secrets, session files | tmpfs with a `size` |
| Writable paths for a `--read-only` container | tmpfs (ephemeral) or volume (persistent) |

## Volume commands

```bash
docker volume create NAME
docker volume create --label course=docker-practice NAME
docker volume ls
docker volume ls -f dangling=true            # not referenced by any container (includes named!)
docker volume ls -f label=course=docker-practice
docker volume inspect NAME
docker volume inspect -f '{{.Mountpoint}}' NAME
docker volume rm NAME                        # refuses while a container uses it
docker volume prune                          # unused ANONYMOUS volumes only (Engine 23+)
docker volume prune --all                    # every unused volume, named included - careful
```

## Lifecycle at a glance

| Action | Writable layer | Named volume | Anonymous volume | tmpfs |
| --- | --- | --- | --- | --- |
| `stop` / `start` | kept | kept | kept | lost |
| `rm` | lost | kept | orphaned | lost |
| `rm -v` | lost | kept | deleted | lost |
| `run --rm` exits | lost | kept | deleted | lost |
| `volume rm` | n/a | deleted | n/a | n/a |

## Inspecting what is mounted

```bash
docker inspect -f '{{json .Mounts}}' CONTAINER
docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}}{{.Source}} -> {{.Destination}} rw={{.RW}}{{println}}{{end}}' CONTAINER
docker image inspect -f '{{json .Config.Volumes}}' IMAGE     # does the image declare VOLUME?
docker diff CONTAINER                                        # A/C/D changes in the writable layer
docker exec CONTAINER ls -ldn /data                          # numeric owner and mode of the mountpoint
docker exec CONTAINER id                                     # which UID/GID the process runs as
```

## Browsing a volume without a running app

```bash
docker run --rm -v NAME:/v:ro alpine:3.22 ls -la /v
docker run --rm -v NAME:/v:ro alpine:3.22 du -sh /v
docker run --rm -it -v NAME:/v alpine:3.22 sh               # interactive, read-write
```

## Backup and restore

```bash
# Backup a volume to ./backups (stop writers first, or use the app's own dump tool)
docker run --rm -v NAME:/data:ro -v "$(pwd)/backups:/backup" alpine:3.22 \
  tar czf /backup/NAME.tgz -C /data .

# List the archive with numeric owners
docker run --rm -v "$(pwd)/backups:/backup:ro" alpine:3.22 tar tzvf /backup/NAME.tgz

# Restore into a NEW, empty volume
docker volume create NAME-restored
docker run --rm -v NAME-restored:/data -v "$(pwd)/backups:/backup:ro" alpine:3.22 \
  tar xzf /backup/NAME.tgz -C /data

# Copy a volume to another volume
docker run --rm -v SRC:/from:ro -v DST:/to alpine:3.22 sh -c 'cp -a /from/. /to/'
```

## Postgres

```bash
docker run -d --name pg -e POSTGRES_PASSWORD=... -v pgdata:/var/lib/postgresql/data postgres:16-alpine
docker run -d --name pg -e POSTGRES_PASSWORD=... -v pgdata18:/var/lib/postgresql postgres:18-alpine

docker exec pg pg_isready -U postgres                        # readiness
docker exec pg psql -U postgres -c 'SELECT version();'

# Logical backup: write inside the container, then copy out (safe on every shell)
docker exec pg pg_dump -U postgres -Fc -f /tmp/app.dump postgres
docker cp pg:/tmp/app.dump ./app.dump

# Restore into another container
docker cp ./app.dump pg2:/tmp/app.dump
docker exec pg2 pg_restore -U postgres -d postgres /tmp/app.dump

# Change the password on an EXISTING volume (env var will not do it)
docker exec pg psql -U postgres -c "ALTER USER postgres PASSWORD 'new-value';"
```

On bash, `docker exec pg pg_dump -Fc postgres > app.dump` is fine. On **Windows PowerShell 5.1** it
corrupts the file (UTF-16 re-encoding). Use `docker cp`.

## Permissions quick reference

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `EACCES` on a fresh volume | Mount path not in the image, so it is root-owned | Create and `chown` the directory in the Dockerfile |
| `EACCES` on Linux only | Bind mount owned by a different host UID | `--user "$(id -u):$(id -g)"`, or fix host ownership |
| `EACCES` on an existing file | File created by an earlier run as root | One-off `chown -R`, then stop running as root |
| `EROFS` | `:ro` mount or `--read-only` root filesystem | Mount a writable volume or tmpfs at that path |
| `Permission denied` on SELinux hosts | Missing relabel | Add `:z` or `:Z` to the bind mount |

```bash
# One-off ownership fix for an existing volume
docker run --rm -v NAME:/data alpine:3.22 chown -R 1000:1000 /data
```

## Disk usage

```bash
docker system df
docker system df -v
docker volume ls -q -f label=course=docker-practice          # review before deleting
docker volume rm $(docker volume ls -q -f label=course=docker-practice)
```

PowerShell equivalent of the last line:

```powershell
docker volume ls -q -f label=course=docker-practice | ForEach-Object { docker volume rm $_ }
```

## Quick decision table

| Question | Answer |
| --- | --- |
| Where does a database's data go? | A named volume at the image's documented data path |
| Should my Dockerfile use `VOLUME`? | Rarely; declare mounts at run time |
| Does a new image refresh files in an existing volume? | No; copy-up only fills an empty volume |
| Is a volume a backup? | No |
| `tar` a running database? | No; use its dump tool, or stop it first |
| Fix `EACCES` with `chmod 777`? | Never |
| Clean up with `prune`? | Only on a machine with nothing to lose; otherwise by name or label |
