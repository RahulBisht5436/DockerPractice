# Exercise 4 - Explanation

## The numbers

Five runs each, Docker Desktop on Windows 11, project on the Windows filesystem:

```
rebuild: 6273 6229 6247 6274 6188 (ms)
watch:   1186 1167 1216 1000 1181 (ms)
bind:    timeout>15s timeout>15s timeout>15s (ms)
```

| Loop | Median save-to-served | Notes |
| --- | --- | --- |
| Rebuild (`up -d --build --wait api`) | **6.2 s** | Build context upload, the cached `npm ci` layer, a new image, a new container, and the startup connection to Postgres |
| Bind mount + `node --watch` | **Never** | File-change events from the Windows host do not reach the Linux VM, so `node --watch` never fires |
| `develop.watch` sync + `node --watch` | **1.2 s** | Compose detects the change, copies the file into the container, and the event fires inside the VM |

### Why the bind mount never reloads here

This is Week 03 exercise 3 again. The file **is** updated inside the container immediately, because the
bind mount shows the same bytes. But `node --watch` relies on inotify events, and edits made on the
Windows side of a Docker Desktop bind mount do not generate inotify events inside the VM. On Linux, or
with the project in the WSL 2 filesystem, the same override reloads in about a second. Polling watchers
also work, at a CPU cost.

### Why `develop.watch` works

Compose watches the files **on the host**, with the host's own file-watching API, and when something
changes it copies the file into the running container through the Docker API. The copy is a write
**inside** the VM, so inotify fires there and `node --watch` restarts the process. That makes it
independent of how the host filesystem is shared, which is the point of the feature.

The 1.2 seconds is mostly Compose's change debounce, plus a Node restart and the API's startup
connection to Postgres. The sync itself is fast.

## Task 5: ownership after sync

```
synced file in the container: -rwxr-xr-x    1 node     node            60 Dec  8 13:11 src/message.js
```

(`measure-reload.sh` prints this at the end of a watch run.)

The synced file belongs to the container's user, `node`, so syncing into a non-root container works here.
Syncing **into** a directory the container user cannot write (for example, root-owned files copied with
`COPY` and never `chown`ed) can fail; if it does, `COPY --chown=node:node` in a development stage is the
fix (Week 06 covers dev and prod targets).

## Task 6: the other actions

```yaml
develop:
  watch:
    - action: sync          # copy changed files; the app's own watcher reloads
      path: ./workdir/src
      target: /app/src
    - action: rebuild       # dependencies changed: a new image is required
      path: ./workdir/package-lock.json
```

- **`sync`** suits anything with its own reload: `node --watch`, nodemon, Vite, Flask debug mode.
- **`sync+restart`** copies, then restarts the container. Use it for processes that only read files at
  startup, such as an nginx or application config file.
- **`rebuild`** builds a new image and recreates the container. It is required for dependency changes,
  because `npm ci` runs at build time. Syncing `package.json` alone would leave `node_modules` stale.

## Recommendation

On Docker Desktop with the project on the Windows or macOS filesystem: **`develop.watch`**, with
`sync` for source and `rebuild` for lockfiles. It is about 5 times faster than rebuilding and, unlike the
bind mount, it works at all.

On Linux, or in the WSL 2 filesystem: bind mounts work and are equally fast, but `develop.watch` is still
worth standardising on because the same file then behaves the same for every developer on every platform.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Bind mount on Docker Desktop with an inotify watcher | No reloads | `develop.watch`, or move the project into WSL 2 |
| Syncing `node_modules` | Slow syncs, wrong-platform native modules | Never sync dependencies; `rebuild` on lockfile changes |
| `sync` with no watcher in the container | Files change, process keeps old code | `node --watch`, or `sync+restart` |
| A `develop:` section in the production file | Harmless at runtime, but confusing | Keep it in a dev override |
