# Week 03 Resources - Data and Storage

## Videos

### 1. Docker Volumes explained in 6 minutes
- **Channel**: TechWorld with Nana
- **Link**: https://www.youtube.com/watch?v=p2PH_YPCsis
- **Length**: 6 minutes
- **Level**: Beginner
- **Why**: The fastest clear explanation of the three mount types (host, anonymous, named) and why named
  volumes are the production default. Watch it before reading the concepts file.
- **One correction to carry with you**: the video describes data as being "replicated" between the host
  and the container. Nothing is copied. A mount makes the same directory visible in two places, which is
  why writes appear instantly on both sides and why deleting on one side deletes on the other. The only
  real copy is the one-time copy-up into an empty volume, covered in concepts section 5.

### 2. Docker Volumes Demo (Docker Tutorial 13)
- **Channel**: TechWorld with Nana
- **Link**: https://www.youtube.com/watch?v=SBUCYJgg4Mk
- **Level**: Beginner
- **Why**: The companion demo. It persists MongoDB data with a named volume in Compose and shows the data
  surviving a restart. It uses Compose, which arrives in Week 05; that is fine, because the `volumes:`
  lines map one-to-one onto the `-v` flags you use this week.

### 3. Docker Tutorial for Beginners [FULL COURSE in 3 Hours] - volumes chapter
- **Channel**: TechWorld with Nana
- **Link**: https://www.youtube.com/watch?v=3c-iBn73dDE
- **Level**: Beginner
- **Why**: If you watched the Week 02 chapter, the volumes section near the end of the same course
  continues the same project, so the context carries over.

## Official documentation (read these properly)

| Topic | Link |
| --- | --- |
| Storage overview: volumes vs bind mounts vs tmpfs | https://docs.docker.com/engine/storage/ |
| Volumes | https://docs.docker.com/engine/storage/volumes/ |
| Bind mounts | https://docs.docker.com/engine/storage/bind-mounts/ |
| tmpfs mounts | https://docs.docker.com/engine/storage/tmpfs/ |
| Storage drivers (overlay2, copy-on-write) | https://docs.docker.com/engine/storage/drivers/ |
| `VOLUME` instruction | https://docs.docker.com/reference/dockerfile/#volume |
| `docker volume prune` (note the `--all` flag) | https://docs.docker.com/reference/cli/docker/volume/prune/ |
| WSL 2 best practices (where to keep your files) | https://docs.docker.com/desktop/features/wsl/best-practices/ |
| User namespace remapping | https://docs.docker.com/engine/security/userns-remap/ |
| Rootless mode | https://docs.docker.com/engine/security/rootless/ |

The two to read end to end are **Volumes** and **Bind mounts**. The volumes page's section on
"populating a volume using a container" is the official statement of the copy-up behaviour.

## Database-specific reading

- **Postgres official image on Docker Hub**: https://hub.docker.com/_/postgres. Read the sections on
  `PGDATA`, "Initialization scripts" and the 18+ data directory layout. Most Postgres-in-Docker incidents
  come from people who never read this page.
- **PostgreSQL manual, Backup and Restore**: https://www.postgresql.org/docs/current/backup.html. Read the
  introductions to SQL dump, file system level backup and continuous archiving. They explain, from the
  database authors, why a file copy of a running cluster is not a backup.

## Tools

### A throwaway container is the volume browser
There is no `docker volume ls-files`. The idiomatic way to look inside a volume is:
```bash
docker run --rm -v VOLUME:/v:ro alpine:3.22 sh -c 'ls -la /v && du -sh /v'
```
Mount read-only unless you mean to change something.

### restic
- **Link**: https://restic.net/
- **Why**: Once `tar` into a directory stops being enough, restic gives you encrypted, deduplicated,
  incremental backups to S3, Azure Blob, Backblaze or SFTP, and it runs perfectly well in the same
  helper-container pattern as exercise 5. Optional this week. Worth knowing it exists.

## Suggested media diet for this week

1. Nana's 6-minute volumes video (6 minutes).
2. The **Volumes** docs page, in full (20 minutes).
3. The Postgres Docker Hub page sections listed above (15 minutes).
4. The **WSL 2 best practices** page if you are on Windows (5 minutes); it explains the exercise 3 results.

Everything else is optional depth.
