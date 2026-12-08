# Week 05 Solutions

Each folder holds a `commands.sh` that reproduces the exercise end to end, an `explanation.md` with the
reasoning, the real output and the usual mistakes, and the solution Compose or config files.

**All output in these solutions is real**, captured on Docker Desktop with the WSL 2 backend (Docker
Engine 29.4.3, Compose v5.1.4, Windows 11) using the `week05-jobs` image in this repository. The
exercise 4 numbers are platform-dependent: on Linux, the bind-mount loop works and is about as fast as
`develop.watch`.

## Contents

| Folder | Exercise | Solution files |
| --- | --- | --- |
| [exercise-01/](exercise-01/) | Translate `docker run` to Compose, prove equivalence | `compose.yaml` |
| [exercise-02/](exercise-02/) | Startup ordering: healthchecks, conditions, app retry | `compose.yaml` |
| [exercise-03/](exercise-03/) | Configuration precedence, override files, profiles | (uses the exercise files) |
| [exercise-04/](exercise-04/) | Dev loop: rebuild versus bind mount versus `develop.watch` | `compose.bind.yaml`, `compose.watch.yaml` |
| [exercise-05/](exercise-05/) | Operations: scaling, proxy DNS, one-offs, stop, `down -v` | `default.conf.template`, `compose.fix.yaml` |

## Headline results, if you only read one thing

| Measurement | Result |
| --- | --- |
| First `up` on a fresh volume with bare `depends_on` (ex. 2) | `api`, `worker`, `migrate` exit 1 with `ECONNREFUSED`; the second `up` works |
| Socket `pg_isready` during first init (ex. 2) | Reported ready at 0.60 s, then not ready; TCP ready at 0.84 s |
| API start 20 s before the database, `DB_CONNECT_ATTEMPTS=1` versus `15` (ex. 2) | 3 crash restarts versus 0 |
| Container env precedence (ex. 3) | `run -e` > `environment:` > `env_file:` > image `ENV` |
| Save-to-served, rebuild versus `develop.watch` versus bind mount (ex. 4) | 6.2 s versus 1.2 s versus never (Windows host) |
| 30 jobs of 200 ms, 1 versus 3 workers (ex. 5) | 6.9 s versus 2.5 s, split 10/10/10 |
| `--scale api=3` behind a default nginx upstream (ex. 5) | 30 of 30 requests to the original replica |
| Same, with `resolve` and a shared `zone` (ex. 5) | 30/30/30 of 90 |

## Running the scripts

The scripts are bash. On Windows, run them from Git Bash or a WSL shell. Each script uses its own Compose
project, removes it with `down -v` at the end, and deletes any `.env` it created. They use only the
practice password `change-me-local-only`.

Exercise 2 takes about three minutes and exercise 5 about four, because both deliberately wait for
outages, restarts and DNS refreshes.
