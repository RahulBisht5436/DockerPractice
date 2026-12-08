# Exercise 3 - Explanation

## The measured results

```
1. defaults (compose.yaml + compose.override.yaml + .env + defaults.env):
   APP_ENV=development  LOG_LEVEL=debug  GREETING="hello from .env"  NODE_ENV=production
2. shell variable beats .env for interpolation:
   APP_ENV=development  LOG_LEVEL=debug  GREETING="hello from the shell"  NODE_ENV=production
3. run -e beats everything:
   "greeting":"hello from run -e"
4. explicit -f files: no automatic override, CI values instead:
   APP_ENV=ci  LOG_LEVEL=warn  GREETING="hello from .env"  NODE_ENV=production
   ports in CI config: []
   ports in dev config: "published": "18530"
5. a variable set only in .env does not reach the container unless compose.yaml uses it:
   EXTRA_ONLY_IN_DOTENV in container: []
6. required variable missing:
   error while interpolating services.api.environment.PGPASSWORD: required variable PGPASSWORD is
   missing a value: PGPASSWORD must be set - copy .env.example to .env
```

## Task 1: where each value came from

| Variable | Value | Source | Why it won |
| --- | --- | --- | --- |
| `APP_ENV` | `development` | `environment: APP_ENV: ${APP_ENV:-development}` in `compose.yaml` | `environment:` beats `env_file:`, and `APP_ENV` was unset for interpolation, so the default applied. `defaults.env`'s `from-defaults-env` lost |
| `LOG_LEVEL` | `debug` | `compose.override.yaml` | Only `defaults.env` and the override set it; the override's `environment:` beats `env_file:` |
| `GREETING` | `hello from .env` | `.env`, through `${GREETING:-...}` in `compose.yaml` | Interpolation found `GREETING` in `.env`. `defaults.env`'s value lost to `environment:` |
| `NODE_ENV` | `production` | `ENV NODE_ENV=production` in the Dockerfile | Nothing in Compose set it, so the image default stands |

## The two precedence lists

There are **two different mechanisms** with confusingly similar names, and most configuration bugs come
from mixing them up.

**Interpolation**, which fills `${VAR}` in the Compose file before anything runs, highest first:

1. The shell environment of the `docker compose` command
2. `--env-file` files, or `.env` in the project directory
3. Defaults in the file itself: `${VAR:-default}`

**Container environment variables**, which the process sees, highest first:

1. `docker compose run -e VAR=...`
2. `environment:` (after interpolation)
3. `env_file:`
4. `ENV` in the image

**`.env` versus `env_file:`, in one sentence**: `.env` feeds Compose's `${...}` substitution and never
reaches a container by itself (task 5), while `env_file:` loads variables straight into one service's
container and cannot be used for `${...}` in the file.

## Task 3: override files

- With no `-f`, Compose loads `compose.yaml` **and** `compose.override.yaml` automatically. That is
  convenient for development and a trap in CI, where a developer's override could change behaviour.
- Passing any `-f` turns the automatic override off. `-f compose.yaml -f compose.ci.yaml` is exactly
  those two files, merged in order.
- Merging rules: single values (`image`, `command`) are replaced; maps (`environment`, `labels`) are
  merged by key; most lists (`ports`) are **appended**. That is why `compose.ci.yaml` uses `!reset []`.
  Without it, the CI file could add ports but never remove the base file's port. `!override` replaces a
  list or map wholesale.

Use `docker compose -f ... config` to see the result before running it. The merged model is the truth;
the files are inputs.

## Task 5: required variables

`${PGPASSWORD:?message}` makes Compose refuse to start with a clear error. Without it, a missing variable
interpolates as an **empty string** with only a warning, and Postgres would initialise with an empty
password, or the app would start with broken credentials and fail later with a confusing error. Use `:?`
for every value that has no safe default.

Note that the error named `services.api` in this run and `services.db` in another: Compose does not
interpolate services in a fixed order. The variable is the clue, not the service.

## Task 6: profiles

```
default:         api db migrate redis
--profile tools: api db migrate redis shell
```

A service with `profiles:` exists only when one of its profiles is active. Use it for debugging tools,
admin UIs, load generators and seed jobs that should live in the same file but never start by default.

## Task 7: what the password exposure tells you

```
docker compose config:  PGPASSWORD: change-me-local-only
docker inspect:         PGPASSWORD=change-me-local-only
```

Anyone who can run `docker compose config` in the folder, or `docker inspect` on the host (which means
anyone in the `docker` group, which is root-equivalent anyway), can read it. Environment variables also
leak into crash reports, `/proc/<pid>/environ`, child processes and debug endpoints that dump the
environment. Keeping `.env` out of git solves the repository problem only. Week 07 moves the password to
Compose `secrets:`, which mounts it as a file and keeps it out of `inspect`.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Expecting `.env` variables in the container | Variable missing at runtime | Reference it in `environment:`, or use `env_file:` |
| Expecting `env_file` variables in `${...}` | Interpolates as empty | Put it in `.env` or the shell |
| A stale shell variable from an earlier session | "The file says X but I get Y" | Check `env`; shell beats `.env` |
| `-f compose.yaml` in CI but relying on the override | Dev settings missing in CI | Name every file explicitly |
| Lists that cannot be removed in an override | Ports still published in CI | `!reset []` |
| No `:?` on secrets | Empty password accepted | `${VAR:?message}` |
| Committing `.env` | Secrets in git history | `.gitignore` it, commit `.env.example` |
