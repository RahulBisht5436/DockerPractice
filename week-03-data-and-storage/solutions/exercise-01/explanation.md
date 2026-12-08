# Exercise 1 - Explanation

## The completed table

| Action | Observed | Why |
| --- | --- | --- |
| `stop` / `start`, no volume | 2 of 2 notes kept | `stop` ends the process; the container and its writable layer still exist |
| `rm` + `run`, no volume | 0 notes | `rm` deleted the writable layer; the new container has a fresh one |
| `rm` + `run`, named volume | 3 of 3 kept | The volume's lifecycle is independent of any container |
| Seed file appears: empty named volume | Yes | Copy-up: an empty volume is populated from the image |
| Seed file appears: non-empty named volume | No (after deleting it) | Copy-up only runs when the volume is empty |
| Seed file appears: bind mount | No (`seedFilePresent: false`) | Bind mounts never copy up; the host directory hides the image's `/data` |

## Task 1: `docker diff`

```
C /data
A /data/notes.jsonl
```

`A` is added, `C` is changed (the directory's entry list changed), `D` would be deleted. The new file
lives in the container's writable layer. `docker diff` is the quickest way to answer "is this container
writing somewhere it should not?": anything listed there is lost on `rm`. On a well-configured stateful
container it should be nearly empty, because everything important goes to mounts, and mounts are not
shown in `docker diff`.

## Tasks 2 and 3: stop is not rm

A container is not just a process; it is a process plus a filesystem plus configuration. `docker stop`
ends the process and keeps the rest. `docker rm` deletes the rest. Beginners merge the two because
`docker run --rm` and Compose's `down` do both at once.

The practical consequence is about deployment, not about typing `rm` yourself. **Every deploy creates a
new container from the new image.** Data on the writable layer survives restarts and crashes, so it
seems safe for weeks, then disappears on the first release.

## Task 5: the file you never wrote

```
-rw-r--r--    1 1000     1000            50 IMAGE_SEED.txt
-rw-r--r--    1 1000     1000           377 notes.jsonl
```

`IMAGE_SEED.txt` was created by the Dockerfile at build time. When an **empty** volume is first mounted
on a path that has content in the image, Docker copies that content, **including numeric owner and
mode**, into the volume. That ownership detail matters a great deal in exercise 4: it is why the
non-root `node` user (UID 1000) can write to a brand-new volume at `/data` at all.

Note the volume's `Mountpoint`:

```json
"Mountpoint": "/var/lib/docker/volumes/notes-data/_data"
```

On Linux you could `sudo ls` that path. On Docker Desktop it is inside the Linux VM, which is why the
idiomatic way to look at a volume is a throwaway container, not a file browser.

## Task 6: copy-up is a seed, not a sync

After deleting the seed file, starting the image again does not restore it. The volume is not empty
(`notes.jsonl` is there), so nothing is copied.

This is the mechanism behind a real class of bug. An application ships default configuration under a
volume path. Version 2 adds a new default file. Every existing installation keeps running without it,
because their volume was seeded by version 1. Fresh installations work, upgraded ones do not, and the
difference is invisible in the image. If an application needs to add files to existing data on
upgrade, that is a **migration**, and the application's entrypoint must do it explicitly.

## Task 7: bind mounts hide

`"seedFilePresent": false` and an empty `ls`. A bind mount puts the host directory over the image's
directory, and the image's content is simply not visible while it is mounted. Combined with task 6, this
is why the *same image* can behave differently in development (bind mount) and production (named
volume): different mount types give the container different files at the same path.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Assuming `stop` loses data | Unneeded volumes for throwaway state | `stop` keeps the writable layer; only `rm` deletes it |
| Assuming a restart policy protects data | Data loss on first deploy | Persist with a volume |
| Typo in the volume name | "All the data is gone" | `-v` silently created a new empty volume; check `docker volume ls` |
| Expecting new image defaults to appear in an existing volume | Missing config after upgrade | Copy-up only seeds an empty volume |
| Browsing `/var/lib/docker/volumes` on Docker Desktop | Path not found | Use a throwaway container |
