# Week 05 Cheatsheet - Docker Compose

## Lifecycle

```bash
docker compose up -d                      # create or update, in the background
docker compose up -d --wait               # ...and return only when everything is healthy
docker compose up -d --build              # rebuild images with a build: section first
docker compose up -d --force-recreate api # recreate even if the config is unchanged
docker compose up --watch                 # foreground, with develop.watch active
docker compose ps                         # running services; -a includes exited ones
docker compose stop [service]             # stop, keep containers
docker compose start [service]
docker compose restart api                # old config! use `up -d` after editing the file
docker compose down                       # remove containers and networks; KEEP named volumes
docker compose down -v                    # ...and DELETE named volumes (your data)
docker compose down --rmi local           # ...and remove images built by this project
```

## Inspecting

```bash
docker compose config                     # the resolved model: interpolated and merged
docker compose config --services          # service names
docker compose config --profiles          # profile names
docker compose config --environment       # variables used for interpolation
docker compose config -q                  # validate only; non-zero exit if invalid
docker compose logs -f --tail 50 api      # follow one service
docker compose logs --since 5m --no-log-prefix api | jq .
docker compose top                        # processes in every container
docker compose images                     # images used by the project
docker compose ls                         # every Compose project on this engine
```

## Running things

```bash
docker compose exec api sh                # in the running container, as its user
docker compose exec -u root api sh        # as root (debugging only)
docker compose run --rm migrate           # a new one-off container from the service definition
docker compose run --rm -e LOG_LEVEL=debug api node src/print-config.js
docker compose run --rm --no-deps api sh  # skip starting dependencies
docker compose up -d --scale worker=3     # replicas
```

## Files and projects

```bash
docker compose -p myproj up -d            # project name (beats name: in the file)
docker compose -f compose.yaml -f compose.ci.yaml up -d   # explicit files; NO automatic override
docker compose --env-file ./ci.env config # a different interpolation file instead of .env
docker compose --profile tools up -d      # activate a profile
COMPOSE_PROFILES=tools docker compose up -d
```

## Compose file quick reference

```yaml
name: myproj

x-common: &common                     # extension field + anchor
  restart: unless-stopped
  logging:
    options: { max-size: "10m", max-file: "3" }

services:
  api:
    <<: *common
    build: ./app                      # build context
    image: myapp:1.0                  # tag for the built image
    pull_policy: build                # never try to pull it
    command: ["node", "src/api.js"]
    environment:
      LOG_LEVEL: ${LOG_LEVEL:-info}   # default if unset or empty
      DB_PASSWORD: ${DB_PASSWORD:?DB_PASSWORD must be set}
    env_file: [defaults.env]
    ports: ["127.0.0.1:8080:3000"]    # host bind address first
    networks: [front, back]
    volumes:
      - data:/var/lib/app             # named volume
      - ./conf/app.conf:/etc/app.conf:ro   # bind mount
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1:3000/health"]
      interval: 5s
      timeout: 3s
      retries: 5
      start_period: 20s
    depends_on:
      db: { condition: service_healthy }
      migrate: { condition: service_completed_successfully }
    stop_grace_period: 15s
    profiles: [optional]              # omit for always-on services
    develop:
      watch:
        - { action: sync, path: ./app/src, target: /app/src }
        - { action: rebuild, path: ./app/package-lock.json }

networks:
  front: {}
  back: { internal: true }

volumes:
  data: {}
```

## Override tags

```yaml
services:
  api:
    ports: !reset []                  # drop every inherited entry
    volumes: !override                # replace the list instead of merging
      - ./other.conf:/etc/app.conf:ro
```

## Precedence, one more time

| Question | Highest wins, first to last |
| --- | --- |
| What does `${VAR}` become? | Shell, then `.env` / `--env-file`, then `:-default` |
| What does the process see? | `run -e`, then `environment:`, then `env_file:`, then image `ENV` |
| Which files load? | Without `-f`: `compose.yaml` + `compose.override.yaml`; with `-f`: only those listed |

## Gotchas

| Gotcha | Consequence |
| --- | --- |
| `depends_on: [db]` | Waits for the container, not readiness |
| Socket-only `pg_isready` | Healthy during Postgres's temporary init server |
| `.env` variables are not container variables | Missing at runtime unless referenced |
| Any `-f` disables `compose.override.yaml` | Dev settings silently gone, or silently present |
| Lists append when merged | Overrides cannot remove ports without `!reset` |
| `restart` keeps old config | Edits not applied; use `up -d` |
| `container_name:` | That service can never scale |
| Fixed host port | That service can never scale |
| nginx `upstream` resolved at startup | Scaled replicas get no traffic |
| `run` without `--rm` | Exited one-off containers accumulate |
| `down -v` | Deletes the database |
| `config` and `inspect` show environment values | Secrets visible in plain text |
| Bind mount + `--watch` on Docker Desktop | No reloads; use `develop.watch` |
| `version:` key | Obsolete; ignored with a warning |
