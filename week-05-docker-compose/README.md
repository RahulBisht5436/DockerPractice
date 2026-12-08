# Week 05 - Docker Compose

> "It works when I run the five `docker run` commands in the right order." From a fragile shell script
> to a declared, reproducible, multi-service stack, and an honest view of what Compose does and does not
> guarantee.

## Who this week is for

Anyone who can build images (Weeks 01 and 02), persist data (Week 03) and design networks (Week 04), and
who has been gluing containers together by hand. Compose automates exactly the things you did manually
in those weeks. This week makes sure you know which of them it automates, and which problems it only
hides.

## Learning outcomes

By the end of this week you should be able to:

1. Translate a set of `docker run`, `network create` and `volume create` commands into a Compose file,
   and prove the two are equivalent.
2. Explain the Compose project model: project names, service names as DNS names, and the labels Compose
   uses to find its resources.
3. Make startup reliable with healthchecks and `depends_on` conditions, and explain why the application
   must still retry its dependencies.
4. Predict where every environment variable's value comes from, and distinguish `.env` interpolation
   from container environment variables.
5. Layer configuration with override files, `!reset`, `!override` and profiles, and inspect the result
   with `docker compose config`.
6. Build a fast development loop with `develop.watch`, and explain why bind mounts with file watchers fail
   on Docker Desktop.
7. Scale services, and explain why a reverse proxy does not see new replicas by default.
8. Run one-off tasks, stop services cleanly, and know exactly what `docker compose down -v` destroys.

## Time budget

Roughly 8 to 10 hours.

- Reading `01-concepts.md`: 2 hours
- Videos from `02-resources.md`: 1.5 hours
- Exercises 1 to 5: 4 to 5 hours
- Solutions and interview questions: 1.5 hours

## Prerequisites

- Weeks 01 to 04 completed, especially Week 04's networks and embedded DNS.
- About 600 MB of free disk: `node:24-alpine`, `postgres:18-alpine`, `redis:8-alpine`,
  `nginx:1.29-alpine` and `nicolaka/netshoot:v0.14`.
- `docker compose version` reports v2.20 or newer (`develop.watch`, `!reset` and `include` need it). This
  course was measured with Compose v5.1.4.
- **Windows users**: the solution scripts are bash; run them from Git Bash or WSL. Compose commands
  themselves work the same in PowerShell; use `curl.exe`, not the `curl` alias.

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | The project model, startup ordering, configuration, overrides, dev loop, scaling, operations |
| [02-resources.md](02-resources.md) | Videos and the official Compose documentation |
| [03-cheatsheet.md](03-cheatsheet.md) | Every Compose command and file key used this week, with the gotchas |
| [interview-questions.md](interview-questions.md) | Level 1, 2 and 3 questions on Compose |
| [exercises/](exercises/) | A four-service jobs application and five exercises |
| [solutions/](solutions/) | Worked solutions with real measured output |

## Suggested order

1. Read `01-concepts.md` sections 1 to 4 (why Compose, the project model, the file).
2. Read [exercises/app/README.md](exercises/app/README.md), then do exercise 1.
3. Read sections 5 and 6 (startup ordering, healthchecks), then do exercise 2.
4. Read sections 7 to 9 (configuration, overrides, profiles), then do exercise 3.
5. Read section 10 (the development loop), then do exercise 4.
6. Read sections 11 to 13 (scaling, operations, Compose in production), then do exercise 5.
7. Work through the interview questions.

## Completion checklist

- [ ] I translated the manual stack and proved equivalence with a diff, not by eye.
- [ ] I reproduced the first-start `ECONNREFUSED` failure and can explain why the second start works.
- [ ] I can explain why `pg_isready` should check TCP, not the socket.
- [ ] I started the API with no database and watched retries prevent a crash loop.
- [ ] I can predict the value and source of every variable in exercise 3 before running it.
- [ ] I can explain the difference between `.env` and `env_file:` in one sentence.
- [ ] I measured all three development loops and know why the bind mount fails on my platform (or works).
- [ ] I scaled the API behind nginx, saw the proxy ignore new replicas, and fixed it.
- [ ] I know which volumes `docker compose down -v` deletes, and I never run it by habit.

## Common traps this week

- Bare `depends_on: [db]`, which waits for the container to start, not for the database to be ready.
- Relying on Compose ordering instead of retrying in the application.
- Thinking variables in `.env` reach containers automatically.
- Forgetting that `compose.override.yaml` loads automatically, and that any `-f` turns that off.
- Expecting an override file to remove a list entry such as a port; lists are appended.
- Secrets in `environment:`, visible in `docker compose config` and `docker inspect`.
- Bind mounts with `node --watch` on Docker Desktop with a Windows or macOS project folder.
- Publishing a port on a service you want to scale.
- A reverse proxy that resolved its backends once at startup.
- `docker compose down -v` as the routine way to stop a stack.
- No `name:`, so the project name depends on the folder.

---

Previous: [Week 04 - Networking](../week-04-networking/README.md) |
Next: [Week 06 - Advanced Builds](../week-06-advanced-builds/README.md)
