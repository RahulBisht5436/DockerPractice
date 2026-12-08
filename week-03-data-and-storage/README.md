# Week 03 - Data and Storage

> "Why did my containerized Postgres lose everything?" From disposable containers to data you can
> keep, move, back up and restore.

## Who this week is for

Anyone who can build and run an image (Weeks 01 and 02) and has never thought hard about where a
container's bytes actually live. This is the week that prevents the most expensive beginner mistake in
Docker, which is losing a database, and the most annoying intermediate one, which is a permission error
that only happens on Linux.

## Learning outcomes

By the end of this week you should be able to:

1. State exactly what survives `docker stop`, `docker rm`, `docker rm -v` and a redeploy.
2. Choose between a named volume, a bind mount and a tmpfs mount, and justify the choice in one sentence.
3. Explain volume copy-up, and the two bugs it causes (missing new defaults, root-owned mountpoints).
4. Explain the `VOLUME` instruction and find the orphaned anonymous volumes it leaves behind.
5. Run Postgres with correctly persisted data, and explain why init variables are ignored on an
   existing volume.
6. Diagnose `EACCES` and `EROFS` errors for a non-root container, and fix them without `chmod 777` or
   `--user root`.
7. Set up a bind-mounted development loop, and explain the Docker Desktop performance, file-event and
   permission differences.
8. Back up a volume, restore it into a new one, and take a consistent logical database backup.
9. Clean up Docker storage safely, deleting by name or label rather than by prune.

## Time budget

Roughly 7 to 9 hours.

- Reading `01-concepts.md`: 2 hours
- Videos from `02-resources.md`: 30 minutes
- Exercises 1 to 5: 4 to 5 hours
- Solutions and interview questions: 1.5 hours

## Prerequisites

- Weeks 01 and 02 completed.
- Docker Engine 23 or later (`docker version`). The `volume prune` behaviour described this week changed
  in 23.0.
- About 500 MB of free disk for the Postgres and Node images.
- **Windows users**: commands are given for PowerShell and bash. Two Windows-specific behaviours are part
  of the curriculum rather than footnotes: bind-mount semantics on Docker Desktop (exercise 3), and
  binary output redirection in Windows PowerShell 5.1 (exercise 5). For sending JSON from PowerShell,
  use `Invoke-RestMethod`, because Windows PowerShell 5.1 strips the inner quotes when it passes JSON
  to `curl.exe`.

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | Writable layer, volumes, bind mounts, tmpfs, permissions, databases, backups |
| [02-resources.md](02-resources.md) | Videos and the official storage documentation |
| [03-cheatsheet.md](03-cheatsheet.md) | Every storage command and flag, with the gotchas |
| [interview-questions.md](interview-questions.md) | Level 1, 2 and 3 questions on data and storage |
| [exercises/](exercises/) | Five exercises, including a bind-mount benchmark and a permissions lab |
| [solutions/](solutions/) | Worked solutions with real measured output |

## Suggested order

1. Read `01-concepts.md` sections 1 to 6 (lifecycle, volumes, copy-up, `VOLUME`).
2. Do exercises 1 and 2.
3. Read sections 7 to 9 (bind mounts, tmpfs, permissions).
4. Do exercises 3 and 4.
5. Read sections 10 to 12 (databases, backups, cleanup), then do exercise 5.
6. Compare with `solutions/`, then work through the interview questions.

## Completion checklist

- [ ] I can fill in the "what survives what" table from memory.
- [ ] I found an orphaned anonymous volume left by a database container, and explained where it came from.
- [ ] I reproduced the "`POSTGRES_PASSWORD` is ignored" behaviour and can explain it in one sentence.
- [ ] I measured bind-mount versus volume I/O on my own machine, and I know which one my `node_modules`
      should live on.
- [ ] I reproduced `EACCES` for a non-root container and fixed it at least two different ways.
- [ ] I backed up a volume, restored it into a new volume, and proved the app could write to the restored copy.
- [ ] I took a `pg_dump` backup and restored it into a fresh database.
- [ ] I can say what `docker volume prune` deletes on my engine version, and I clean up by name or label.

## Common traps this week

- Running a database with no `-v` and trusting that the data is "in the container".
- Mounting the volume at the wrong path. The data goes to an anonymous volume and the mistake stays
  hidden until the first redeploy.
- A typo in a volume name, which silently creates a new empty volume.
- Bind-mounting a project over `/app` and hiding the image's `node_modules`.
- "Fixing" permission errors with `--user root` or `chmod 777`.
- Treating a volume as a backup.
- Running `docker volume prune` on a machine that holds data you care about.

---

Previous: [Week 02 - Images and Dockerfiles](../week-02-images-and-dockerfiles/README.md) |
Next: [Week 04 - Networking](../week-04-networking/README.md)
