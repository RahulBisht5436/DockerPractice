# Exercise 1 - Explanation

## The translation

`compose.yaml` in this folder is `manual-stack.sh` line by line; each line's comment names the flag it
replaces. The mapping, in one table:

| `docker` command or flag | Compose |
| --- | --- |
| `docker network create w5m-front` | top-level `networks: front:` |
| `docker network create --internal w5m-back` | `networks: back: internal: true` |
| `docker volume create w5m-pgdata` | top-level `volumes: pgdata:` |
| `--name w5m-db --network-alias db` | the service key `db:` (it is both the DNS name and part of the container name) |
| `-e KEY=value` (repeated) | `environment:`; shared values in an `x-` extension field with a YAML anchor |
| `-v w5m-pgdata:/var/lib/postgresql` | `volumes: - pgdata:/var/lib/postgresql` |
| `-p 127.0.0.1:18510:3000` | `ports: - "127.0.0.1:18510:3000"` |
| `--network a` + `docker network connect b` | `networks: [front, back]` |
| `--health-cmd ... --health-interval 2s` | `healthcheck:` |
| `--restart unless-stopped` | `restart: unless-stopped` |
| the `wait_healthy` shell loop | `depends_on: db: condition: service_healthy` |
| `docker run --rm ... node src/migrate.js` before starting the app | a `migrate` service plus `condition: service_completed_successfully` |
| `--label course=docker-practice` | `labels:` |

The script needed 70 lines of bash, including a polling function and ordering that only works because
the commands run top to bottom. The Compose file states the same intent as data: what depends on what,
and what "ready" means. Ordering, waiting and creation are Compose's job.

## Proving equivalence

The solution script inspects every container in both stacks with the same template and diffs the
results, with names and network prefixes stripped and passwords masked:

```
--- diff manual compose
2c2
< postgres:18-alpine | cmd=["postgres"] | restart=unless-stopped | ports={} | health=["CMD-SHELL","pg_isready -h 127.0.0.1 -U jobs -d jobs"] | mounts=/var/lib/postgresql | nets=back
---
> postgres:18-alpine | cmd=["postgres"] | restart=unless-stopped | ports={} | health=["CMD","pg_isready","-h","127.0.0.1","-U","jobs","-d","jobs"] | mounts=/var/lib/postgresql | nets=back
5c5
< redis:8-alpine | cmd=["redis-server","--appendonly","yes"] | restart=unless-stopped | ports={} | health=["CMD-SHELL","redis-cli ping"] | mounts=| nets=back
---
> redis:8-alpine | cmd=["redis-server","--appendonly","yes"] | restart=unless-stopped | ports={} | health=["CMD","redis-cli","ping"] | mounts=| nets=back
```

Images, commands, restart policies, ports, mounts, networks and every application variable are
identical. The only difference is the healthcheck **form**: `--health-cmd` always produces `CMD-SHELL`
(run through `/bin/sh -c`), while the Compose list syntax produces `CMD` (exec form, no shell). Both work
here. Exec form avoids depending on a shell in the image and avoids quoting surprises; use the string form,
`test: pg_isready -h 127.0.0.1`, only when you need shell features. It is the same exec-versus-shell
distinction as `CMD` in a Dockerfile (Week 02).

"Prove equivalence" is the habit that matters. A translation that "seems to work" can silently drop an
`internal: true`, a bind address or a restart policy, and nothing fails until the day it matters.

## What Compose added

```
com.docker.compose.config-hash=bc45f9f6075ecad4dadedfc56facba81d4fb385df1741a98e44c5556f25a0993
com.docker.compose.container-number=1
com.docker.compose.depends_on=migrate:service_completed_successfully:false
com.docker.compose.oneoff=False
com.docker.compose.project.config_files=C:\...\solutions\exercise-01\compose.yaml
com.docker.compose.project=week05-translate
week05-translate_back:  [week05-translate-api-1 api]
week05-translate_front: [week05-translate-api-1 api]
```

- **Names**: containers are `<project>-<service>-<n>`, networks and volumes `<project>_<name>`. The project
  name comes from `name:` in the file, or `-p`, or `COMPOSE_PROJECT_NAME`, and otherwise from the
  directory name. Set it explicitly: two checkouts of the same repository in folders with the same name
  would otherwise share containers and volumes.
- **DNS aliases**: every service is resolvable by its **service name** on each of its networks, which is
  what `--network-alias` did by hand.
- **Labels**: Compose finds its own resources by these labels. `config-hash` is how `docker compose up`
  decides whether a container must be recreated: change the service definition and the hash changes.
- **A default network**, `<project>_default`, for any service that does not list networks. This solution
  lists networks explicitly, because the internal back network is part of the design.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Forgetting `internal: true` | The database tier can reach the internet | Declare it on the network |
| `depends_on: [db]` (bare list) | Starts after the container starts, not when it is ready | `condition: service_healthy` |
| A `migrate` service without `service_completed_successfully` | API starts before tables exist | Use the condition |
| Copy-pasting environment blocks | They drift apart | `x-` extension field with an anchor |
| No `name:` | Project name changes with the folder | Set `name:` |
| `ports: - 18510:3000` | Published on every interface | `127.0.0.1:18510:3000` |
