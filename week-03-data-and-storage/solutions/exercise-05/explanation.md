# Exercise 5 - Explanation

## Part A: volume backup and restore

```
drwxr-xr-x 1000/1000         0 ./
-rw-r--r-- 1000/1000       377 ./notes.jsonl
restored count: 3
append after restore: HTTP 201
count after append: 4
```

Four details make this a backup rather than a copy:

1. **The source is mounted `:ro`.** A backup job must not be able to damage what it is backing up. A typo
   in a `tar` command with a writable source mount can destroy the data you were protecting.
2. **Numeric ownership is preserved** (`1000/1000` in the listing). `tar` running as root inside the
   helper container records and restores owners by number. Restore with a tool that drops ownership (a
   Windows zip, a naive `cp`) and the restored volume is root-owned, which gives you exercise 4's
   `EACCES` in the middle of an incident.
3. **Restore into a new volume, never over the original.** `restore-volume.sh` refuses a non-empty
   target. During an incident, the damaged volume is evidence and your fallback; overwriting it removes
   both at once. Restore alongside, verify, then switch the application over by changing which volume
   it mounts.
4. **The write is the real test.** A read proves the data is there. Only a successful write by the
   non-root application proves the restored volume is *usable*: right ownership, right mode, not
   read-only. That is why the acceptance criterion is `HTTP 201`, not a matching count.

`backup-volume.sh` also writes a SHA-256 next to each archive, and `restore-volume.sh` refuses an
archive that does not match, which was tested by appending one byte:

```
sha256sum: WARNING: 1 of 1 computed checksums did NOT match
error: checksum mismatch for notes-data-....tgz; refusing to restore
```

Silent corruption in backup storage is rare and catastrophic, and a checksum costs one line.

## Part B: logical database backup

```
app.dump: 1446 bytes
restored rows: 3
```

**Why `pg_dump` and not `tar` of `pgdata`**: `pg_dump` reads the database inside a single transaction
snapshot, so the dump is consistent even while the database keeps serving writes. A `tar` of the data
directory captures each file at a different instant; with Postgres running, those files can disagree
with each other and with the write-ahead log, so the copy may refuse to start or start with silent
corruption. A file-level copy is only safe with the database stopped.

Logical dumps have two further advantages: they restore into a **different major version** (the standard
way to move from 16 to 18 for small databases), and they are usually much smaller than the data
directory (1,446 bytes here, against about 40 MB for `pgdata`). Their cost is restore time on large
databases, which is where physical backups (`pg_basebackup` plus WAL archiving) take over.

The custom format (`-Fc`) is compressed and lets `pg_restore` restore selectively (one table, schema
only) and in parallel (`-j`). Plain SQL (`-Fp`) is human-readable and restores with `psql`.

### The Windows PowerShell 5.1 trap

```
app.dump           1446 bytes   restores fine
app-redirect.dump  2942 bytes   pg_restore: error: input file does not appear to be a valid archive
```

Windows PowerShell 5.1 does not pass native command output through as bytes. It decodes it as text and
re-encodes it as UTF-16 when redirecting with `>`, which roughly doubles the size and destroys any binary
format. The backup command "succeeds", produces a file, and the problem is only discovered at restore
time, which is the worst possible moment.

Safe patterns on every shell: write the file inside the container (`pg_dump -f /tmp/app.dump`) and
`docker cp` it out, or write it into a bind-mounted directory. PowerShell 7.4 and later pass bytes through
native redirection correctly, but a backup procedure should not depend on which shell an operator happens
to open.

## Part C: one run as root

```
{"status":"ok"}
{"error":"EACCES: permission denied, open '/data/notes.jsonl'","code":"EACCES"} HTTP 500
-rw-r--r--    1 0        0              137 notes.jsonl
```

**Root cause in one sentence**: the run with `--user root` created `notes.jsonl` owned by UID 0 with mode
`0644`, so the normal non-root process can create new files in the directory (which it owns) but cannot
append to that file.

**Why `/health` lied**: the health check tests whether a *new* file can be created in `DATA_DIR`. That
succeeds, because the directory is still owned by UID 1000. The real operation appends to an *existing*
file, which fails. The health check tested a proxy for the capability, not the capability itself.

Two lessons follow, one operational and one about design:

- **"Just this once as root" leaves a residue.** Every file it touches stays root-owned after the run.
  The clean-up is a one-off `chown -R 1000:1000` from a throwaway root container, which is what the script
  does, and afterwards the write returns `201`.
- **Health checks should exercise the real dependency path** where that is cheap: here, opening the
  actual notes file for append. A check that passes while every real request fails is worse than no
  check, because it tells the orchestrator to keep sending traffic. Week 07 returns to this when it
  separates liveness from readiness.

## Part D: a reference runbook

```
Restore runbook - notes-data
1. Backups: nightly backup-volume.sh notes-data /backups/notes  (files: notes-data-<UTC timestamp>.tgz + .sha256)
2. Restore: ./restore-volume.sh /backups/notes/<latest>.tgz notes-data-restored-<date>  (refuses non-empty targets, checks the hash)
3. Verify:  run the app on the restored volume on a spare port; GET /notes count is plausible AND POST /notes returns 201
4. Switch:  stop the app, start it with -v notes-data-restored-<date>:/data, re-run step 3 checks; keep the old volume untouched for 7 days
5. RPO: up to 24 h of notes (nightly backups). RTO: about 5 minutes for this dataset; re-measure at every restore drill
```

The detail that makes a runbook trustworthy is in step 5: the RTO is a measured number from the last
drill, not an estimate. If nobody has performed the restore since the runbook was written, the honest RTO
is "unknown".

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Backup source mounted read-write | One typo away from destroying the source | `:ro` |
| Restoring over the damaged volume | No fallback, no evidence | Restore into a new volume |
| Checking the count only | Restored volume unusable by the app | Verify a write as the app user |
| `tar` of a running database | Backup that may not restore | `pg_dump`, or stop the database |
| `pg_dump > file` in Windows PowerShell 5.1 | Corrupt dump, found at restore time | `pg_dump -f` plus `docker cp` |
| Backups that were never restored | Unknown RTO, possibly no backup at all | Scheduled restore drills |
