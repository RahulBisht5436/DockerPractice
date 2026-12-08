# Exercise 4 - Explanation

## Task 1 and 2: the diagnosis

```
"code":"EACCES","reason":"EACCES: permission denied, open '/srv/notes/.write-probe-1-...'"
uid=1000(node) gid=1000(node)
drwxr-xr-x    2 0        0             4096 ... /srv/notes
```

**Root cause in one sentence**: the process runs as UID 1000, and the mountpoint `/srv/notes` is owned
by UID 0 with mode `0755` because the path did not exist in the image, so copy-up had nothing to copy
and Docker created it owned by root.

Two numbers solve almost every container permission problem: **`id`** (who is the process) and
**`ls -ldn`** (who owns the directory, numerically). Use `-n`. Names are looked up in the *container's*
`/etc/passwd`, and for bind mounts the host's UID often has no name inside the container at all, which
makes `ls -l` output misleading.

The app's design helped: it probes writability at startup and in `/health`, and logs the exact error
code. A service that only discovers `EACCES` on its first real write, perhaps hours after deploy, is far
harder to diagnose. **Fail loudly at startup on misconfigured storage.**

## Task 3 and 4: the fixes, ranked

| Rank | Fix | Verdict |
| --- | --- | --- |
| 1 | **Prepare the directory in the image** (`mkdir` + `chown` before `USER`), and mount there | Best. Correct by construction: every new volume inherits the right owner via copy-up. No runtime privilege. |
| 2 | **One-off `chown` from a throwaway root container** | Correct for a volume that already exists with the wrong owner, and for migrating old data. Root is used once, briefly, by a container that does nothing else. |
| 3 | **`--user root`** | Works and is wrong. It discards the privilege boundary the image author chose, so a compromise of the app is now root in the container. It also creates root-owned files that break the next non-root run (exercise 5 Part C). |
| 4 | **`chmod 777`** | Never. It makes the data writable by every UID that can see it: other containers sharing the volume, other host users on a bind mount, and any process an attacker starts. |

The Dockerfile lines that make fix 1 work:

```dockerfile
RUN mkdir -p /data \
 && echo "This file was baked into the image at build time." > /data/IMAGE_SEED.txt \
 && chown -R node:node /data
USER node
```

The `chown` must come **before** `USER node`, because a non-root user cannot give itself ownership.
This pattern is the reason the default `/data` path works for every new volume with no runtime step.

### A subtlety in fix 3a

Remounting the *same* volume at `/data` also worked, because the earlier failed run had written nothing,
so the volume was still empty and copy-up ran, re-owning its root directory to UID 1000. Had the volume
already held root-owned files, it would not have been re-seeded, and fix 2 would be the only clean
option. "It worked when I tried it" depends on the volume's history, which is why understanding the
rule beats remembering the fix.

### Bind mounts on Linux

On Linux, the bind-mount equivalent of this problem is a host directory owned by your login UID (often
1000 or 1001) and a container running as some other UID. The fix depends on who should own the files:

- **Files a developer should own on the host** (generated code, reports):
  `docker run --user "$(id -u):$(id -g)" ...`.
- **Data the application owns**: do not use a bind mount; use a named volume.

On Docker Desktop for Windows you could not reproduce this with a bind mount, because Windows bind mounts
appear as `root:root 0777`. That is why the exercise used a volume at an unprepared path: it reproduces
the Linux behaviour on every platform.

## Task 5: `EROFS`

| Run | Error |
| --- | --- |
| `-v notes-data:/data:ro` | `EROFS` |
| `--read-only`, no mount on `/data` | `EROFS` |

`EROFS` ("read-only file system") is a different failure from `EACCES` and needs a different fix.
Permissions are irrelevant; nobody, not even root, can write to a read-only mount. When you see `EROFS`,
look at mount flags and `--read-only`, not ownership.

## Task 6: read-only root filesystem plus tmpfs

```
drwx------    2 1000     1000            40 ... /data
tmpfs                    16.0M         0     16.0M   0% /data
```

This is the shape of a hardened container (Week 07): the root filesystem cannot be written at all, and
writable paths are granted one at a time. Here `/data` is tmpfs, so notes disappear when the container
stops, which is fine for a cache or scratch directory and wrong for real data, where you would use a
volume instead.

Why `mode` mattered:

```
docker run --rm --tmpfs /scratch alpine:3.22 ls -ldn /scratch
drwxrwxrwt    2 0        0              40 ... /scratch
```

A default tmpfs is `1777`: any process in the container, under any UID, can create files there. For a
directory holding sensitive temporary data, `uid=1000,gid=1000,mode=0700` limits it to the application
user. And `size=16m` matters as much: tmpfs is RAM, so an unbounded one turns a runaway write into memory
exhaustion.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Reading `ls -l` instead of `ls -ln` | Owner shows as a name, or as nothing | Compare numbers with `id` |
| `chown` after `USER` in the Dockerfile | Build fails: operation not permitted | `chown` first, then `USER` |
| Mounting data at a path the image never created | `EACCES` on a fresh volume | Create and `chown` it in the image |
| Treating `EROFS` as a permission problem | `chmod` changes nothing | Check `:ro` and `--read-only` |
| tmpfs with no `size` | Memory exhaustion | Always set `size` |
| tmpfs with default mode for secrets | Readable by any UID in the container | Set `uid`, `gid`, `mode=0700` |
