# Week 05 Resources - Docker Compose

## Videos

### 1. Ultimate Docker Compose Tutorial
- **Channel**: TechWorld with Nana
- **Link**: https://www.youtube.com/watch?v=SXwC9fSwct8
- **Level**: Beginner to intermediate
- **Why**: A complete walkthrough from `docker run` commands to a Compose file, then variables, networks,
  volumes and multiple services. It follows the same path as exercise 1, so watch it before or right
  after that exercise.
- **One thing to carry with you**: like most tutorials, it uses `depends_on` to order startup. Exercise 2
  shows why the bare form is a race, and why the application must retry even with the healthy form.

### 2. Docker Compose will BLOW your MIND!! (a tutorial)
- **Channel**: NetworkChuck
- **Link**: https://www.youtube.com/watch?v=DM65_JyGxCo
- **Level**: Beginner
- **Why**: A fast, energetic introduction that builds a small multi-service stack. Useful if you want a
  lighter first pass before the concepts file.

### Shorter alternatives
- **Docker Compose in 12 minutes**, Jake Wright: https://www.youtube.com/watch?v=Qw9zlE3t8Ko
- **Docker Compose Tutorial**, Programming with Mosh: https://www.youtube.com/watch?v=HG6yIjZapSA
- **Docker Compose Tutorial**, TechWorld with Nana (the older short version):
  https://www.youtube.com/watch?v=MVIcrmeV_6c

## Official documentation (read these properly)

| Topic | Link |
| --- | --- |
| Compose overview | https://docs.docker.com/compose/ |
| Services reference (every service key) | https://docs.docker.com/reference/compose-file/services/ |
| Control startup order | https://docs.docker.com/compose/how-tos/startup-order/ |
| Environment variable precedence | https://docs.docker.com/compose/how-tos/environment-variables/envvars-precedence/ |
| Variable interpolation | https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/ |
| Merging multiple Compose files | https://docs.docker.com/compose/how-tos/multiple-compose-files/merge/ |
| Merge rules reference (`!reset`, `!override`) | https://docs.docker.com/reference/compose-file/merge/ |
| `include` | https://docs.docker.com/compose/how-tos/multiple-compose-files/include/ |
| Profiles | https://docs.docker.com/compose/how-tos/profiles/ |
| File watch (`develop.watch`) | https://docs.docker.com/compose/how-tos/file-watch/ |
| Networking in Compose | https://docs.docker.com/compose/how-tos/networking/ |
| Project names | https://docs.docker.com/compose/how-tos/project-name/ |
| Fragments (anchors) | https://docs.docker.com/reference/compose-file/fragments/ |
| Extension fields (`x-`) | https://docs.docker.com/reference/compose-file/extension/ |
| `docker compose up` reference | https://docs.docker.com/reference/cli/docker/compose/up/ |
| Compose in production | https://docs.docker.com/compose/how-tos/production/ |
| Secrets in Compose (preview of Week 07) | https://docs.docker.com/compose/how-tos/use-secrets/ |

The three to read end to end are **Control startup order**, **Environment variable precedence**, and
**Merge rules**. Most Compose bugs live in those three pages.

## Beyond Docker

### nginx upstream module
- **Link**: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
- **Why**: The reference for `zone` and `server ... resolve`, which exercise 5 uses to make nginx see
  scaled replicas. Read the `server` directive's `resolve` parameter and the `resolver` directive.

## Suggested media diet for this week

1. Nana's Ultimate Docker Compose Tutorial (about 1 hour), before or right after exercise 1.
2. The **Control startup order** page (10 minutes), before exercise 2.
3. The **Environment variable precedence** and **Merge rules** pages (20 minutes), before exercise 3.
4. The **File watch** page (10 minutes), before exercise 4.
5. The **Compose in production** page (10 minutes), after exercise 5.

Everything else is reference material for when you need it.
