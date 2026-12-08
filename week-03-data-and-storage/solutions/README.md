# Week 03 Solutions

Each folder holds a `commands.sh` that reproduces the exercise end to end, plus an `explanation.md` with
the reasoning, the real output, and the mistakes people usually make.

**All output in these solutions is real**, captured on Docker Desktop with the WSL 2 backend
(Docker Engine 29.4.3, Windows 11) against the starter app in this repository. The exercise 3 numbers in
particular are platform-dependent: on native Linux, bind mounts run at roughly native speed, and you
should expect the three targets to be close. The *reasons* are the result, not the absolute numbers.

## Contents

| Folder | Exercise | Reference files |
| --- | --- | --- |
| [exercise-01/](exercise-01/) | Writable layer, named volumes, copy-up | `commands.sh` |
| [exercise-02/](exercise-02/) | Postgres data-loss traps | `commands.sh` |
| [exercise-03/](exercise-03/) | Bind mounts, live reload, benchmark | `commands.sh` |
| [exercise-04/](exercise-04/) | Permissions, `EROFS`, tmpfs | `commands.sh` |
| [exercise-05/](exercise-05/) | Backup and restore | `commands.sh`, `backup-volume.sh`, `restore-volume.sh` |

## Headline results, if you only read one thing

| Measurement | Result |
| --- | --- |
| Notes after `stop` + `start`, no volume (ex. 1) | 2 of 2 kept |
| Notes after `rm` + `run`, no volume (ex. 1) | 0 of 2 |
| Notes after `rm` + `run`, named volume (ex. 1) | 3 of 3 |
| Postgres rows after `rm` + `run`, no `-v` (ex. 2) | `relation "orders" does not exist`; data orphaned in an anonymous volume |
| Login with the new `POSTGRES_PASSWORD` on an existing volume (ex. 2) | `password authentication failed`; the old one works |
| 3,000 small-file writes: named volume versus Windows bind mount (ex. 3) | 30 to 50 ms versus 14.3 to 24.5 s |
| `npm ci`: `node_modules` on volume versus bind mount (ex. 3) | 1.5 to 1.7 s versus 2.6 to 3.2 s |
| `node --watch` reload after an edit on the Windows host (ex. 3) | Never fired |
| Non-root write to a volume at an unprepared path (ex. 4) | `EACCES`, mountpoint `root:root 0755` |
| Binary `pg_dump` through Windows PowerShell 5.1 `>` (ex. 5) | 1,446 bytes became 2,942 and would not restore |

## Running the scripts

The scripts are bash. On Windows, run them from Git Bash or a WSL shell, from the folder that contains
them. Each script creates only labelled or explicitly named resources and removes exactly those at the
end, so it is safe to run on a machine with other Docker projects.
