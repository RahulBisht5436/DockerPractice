# Exercise 3 - Explanation

## Part A: `Cannot find module 'pino'`

```
Error: Cannot find module 'pino'
  code: 'MODULE_NOT_FOUND'
```

**Root cause in one sentence**: the bind mount of the project directory over `/app` hid the image's
`/app/node_modules`, and the host copy of the project has no `node_modules`, so Node found nothing to
load.

The fix is a second mount on the more specific path:

```bash
-v "$DEV:/app" -v /app/node_modules
```

Why it works, in three steps:

1. Docker sorts mounts by path, so `/app/node_modules` is mounted *on top of* the `/app` bind mount.
2. That anonymous volume is empty when created, and the image has content at `/app/node_modules`, so
   **copy-up** fills it from the image. This is the exercise 1 mechanism working for you this time.
3. Node now sees your live source from the host and the Linux-built modules from the image.

Two important properties of this pattern:

- **The modules are Linux builds.** Had you run `npm install` on Windows or macOS and bind-mounted the
  result, any native module would contain host binaries and crash inside the container. This is the same
  correctness bug Week 02's `.dockerignore` prevents, arriving through a different door.
- **The volume goes stale.** When `package-lock.json` changes, the anonymous volume is not empty, so it
  is not re-seeded. Rebuild the image *and* recreate the volume (`docker rm -v`, or Compose's
  `--renew-anon-volumes`). "I added a dependency and it is still missing" is this.

## Part B: live reload

Observed on Docker Desktop with a project under `C:\`:

| Edit made from | File content updated in the container? | `node --watch` restarted? |
| --- | --- | --- |
| Windows host (editor) | Yes (`grep -c` found it) | **No**, even after 10 s |
| Inside the container (`docker exec sed`) | Yes | **Yes**, immediately |

**Root cause in one sentence**: `node --watch` relies on Linux inotify events, and edits made on the
Windows side of a Docker Desktop bind mount update the file but do not generate inotify events inside
the Linux VM.

This is the most confusing kind of failure, because one check (the content) says everything works and
the other (the reload) says nothing does. The in-container edit is the control experiment that isolates
the cause: the watcher works, the mount works, only the event does not cross the boundary.

Fixes, best first:

1. **Move the project into the WSL 2 filesystem** (`\\wsl$\<distro>\home\<you>\...`). Bind mounts from
   there are native Linux mounts inside the same VM, so events, speed and ownership all behave as on
   Linux.
2. **Compose `develop.watch`** (Week 05) syncs changed files into the container through the Docker API,
   so it does not depend on events crossing the boundary.
3. **A polling watcher** (`nodemon --legacy-watch`, `CHOKIDAR_USEPOLLING=true` for webpack and Vite).
   It works everywhere and costs CPU proportional to the number of files watched.

On Linux, and on macOS with recent Docker Desktop versions, host edits generally do propagate. Test
rather than assume, which is the point of the control experiment.

## Part C: the numbers

Measured on Docker Desktop (WSL 2 backend), bind source under `C:\Users\...\AppData\Local\Temp`, five
runs in two sessions (ranges shown, median in brackets):

| Target | Write 3,000 files | Read 3,000 files | Delete |
| --- | --- | --- | --- |
| Container writable layer | 80 to 150 ms (110) | 10 ms | 20 to 60 ms (30) |
| Named volume | 30 to 50 ms (50) | 10 ms | 20 to 30 ms (20) |
| Bind mount from `C:\` | **14,260 to 24,450 ms (15,700)** | **11,130 to 16,850 ms (13,210)** | **8,070 to 12,530 ms (12,120)** |

| `npm ci` for the starter app (418 files) | Two sessions |
| --- | --- |
| `node_modules` on a named volume | 1.5 s, 1.7 s |
| `node_modules` on the bind mount | 3.2 s, 2.6 s |

(The timer has 10 ms resolution, so sub-50 ms figures are "fast", not precise.)

### Reading the results

- **The bind mount is 300 to 500 times slower for small-file operations.** Each create, stat, read and
  unlink is a round trip from the Linux VM to a 9P file server and into NTFS, and the costs that matter
  are per operation, not per byte. You can see the transport in the mount table:
  `C:\ on /data type 9p (rw,...,aname=drvfs;path=C:\...)`.
- **`npm ci` "only" doubled**, because most of its time is network and CPU. A dependency tree of 400 files
  is small. A real frontend project with 50,000 files in `node_modules` lands much nearer the benchmark's
  ratio, which is how teams end up with five-minute installs and 30-second test-suite startups that
  vanish when they move `node_modules` to a volume.
- **The writable layer was slower than the volume for writes** (median 110 ms against 50 ms). New files on
  `overlay2` go through the union filesystem; a volume is a plain directory on the VM's ext4 disk. It is
  a small effect here and a significant one for write-heavy databases, which is a second reason, after
  persistence, to keep database files on a volume.
- **On native Linux** all three rows are close, because a bind mount is just the kernel showing the same
  inode in two places. If your three rows are within a small factor of each other, that is the correct
  result, and the explanation is "no VM boundary".

### So where should `node_modules` live?

On Docker Desktop with a project on the host filesystem: **on a volume**, never on the bind mount. On
Linux, or with the project in WSL 2: either works, and the volume still has the correctness advantage
that the modules are guaranteed to be Linux builds.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Bind-mounting the whole project over `/app` | `Cannot find module` | Add a volume at `/app/node_modules`, or mount only `src/` |
| Running `npm install` on the host to "fix" it | Native module crashes in the container | Let the image build the modules |
| Adding a dependency, not recreating the anonymous volume | Module still missing | Rebuild, then `docker rm -v` or `--renew-anon-volumes` |
| Assuming the watcher is broken | Hours spent on nodemon config | Run the in-container edit control experiment |
| Benchmarking once | Noise read as signal | Three runs, take the median |
